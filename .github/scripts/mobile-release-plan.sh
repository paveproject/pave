#!/usr/bin/env bash
# Decides, per platform, whether a mobile release ships as an OTA update or a native build.
#
# Usage: mobile-release-plan.sh <version> <force native: none|ios|android|both> [<pull request base branch>]
#   With a tag (no base branch): a release older than main's version is a maintenance release.
#   With a pull request into main or release/mobile-*: the base branch says which it is, and
#   <version> is the one the release will carry once merged. Nothing is published either way.
# Env:   IOS_HASH, ANDROID_HASH  fingerprints of the commit to release
#        GH_TOKEN                reads the binaries already shipped (see mobile-ledger.sh)
#        GITHUB_OUTPUT           receives `ios=` and `android=` lines: `ota`, `native` or `skip`
#                                (nothing new to ship on that platform)
# Run from apps/mobile, with EAS authenticated and the app's env vars exported.
set -euo pipefail

TAG_VERSION="$1"
FORCE_NATIVE="$2"
BASE_BRANCH="${3:-}"
MAIN_REF="origin/main"
EAS_BRANCH="production"
SEMVER='^[0-9]+\.[0-9]+\.[0-9]+$'
HASH='^[0-9a-f]{40}$'
SCRIPTS="$(cd "$(dirname "$0")" && pwd)"

error() { echo "::error::$*"; }
fail() { error "$*"; exit 1; }
older_than() { [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -1)" == "$1" ]; }

[[ $TAG_VERSION =~ $SEMVER ]] || fail "Tag version '$TAG_VERSION' isn't <major>.<minor>.<patch>."
[[ $FORCE_NATIVE =~ ^(none|ios|android|both)$ ]] || fail "Force native must be none, ios, android or both, not '$FORCE_NATIVE'."

git fetch --quiet origin main
MAIN_VERSION=$(git show "$MAIN_REF:.release-please-manifest.json" | jq -r '."apps/mobile" // empty') || true
[[ $MAIN_VERSION =~ $SEMVER ]] || fail "Can't read the mobile version from main's .release-please-manifest.json (got '$MAIN_VERSION')."

if [ "$BASE_BRANCH" == "main" ]; then
  MAINTENANCE=false
elif [[ $BASE_BRANCH =~ ^release/mobile-([0-9]+\.[0-9]+)\.x$ ]]; then
  [[ $TAG_VERSION == "${BASH_REMATCH[1]}".* ]] || fail "$TAG_VERSION doesn't belong on $BASE_BRANCH."
  MAINTENANCE=true
elif [ -n "$BASE_BRANCH" ]; then
  fail "$BASE_BRANCH is neither main nor a release/mobile-<major>.<minor>.x branch."
elif [ "$TAG_VERSION" == "$MAIN_VERSION" ]; then
  MAINTENANCE=false
elif older_than "$TAG_VERSION" "$MAIN_VERSION"; then
  MAINTENANCE=true
else
  fail "$TAG_VERSION is newer than main's $MAIN_VERSION: patch the current version from main, not from a release/mobile-* branch."
fi
echo "Release $TAG_VERSION${BASE_BRANCH:+ into $BASE_BRANCH}, main is at $MAIN_VERSION -> maintenance release: $MAINTENANCE"

if [ "$MAINTENANCE" == "true" ] && [ "$FORCE_NATIVE" != "none" ]; then
  fail "$TAG_VERSION is older than main's $MAIN_VERSION (a maintenance release, or main moved on while this run waited): it can't go to the stores."
fi

# Sets LATEST_OTA to the version of the newest update on that platform's runtime, empty if none.
LATEST_OTA=""
read_latest_ota() {
  local platform="$1" hash="$2" json message
  LATEST_OTA=""
  if ! json=$(bunx eas update:list --branch "$EAS_BRANCH" --platform "$platform" --runtime-version "$hash" --limit 10 --json --non-interactive); then
    error "Can't list the $platform updates on runtime $hash."
    return 1
  fi
  if ! message=$(jq -er '(.currentPage | arrays) as $page | [$page[] | select(.isRollBackToEmbedded | not)][0].message // ""' <<< "$json" 2> /dev/null); then
    error "Unexpected output from eas update:list for $platform runtime $hash: $json"
    return 1
  fi
  [ -z "$message" ] && return 0
  if [[ $message =~ Release\ mobile@v([0-9]+\.[0-9]+\.[0-9]+) ]]; then
    LATEST_OTA="${BASH_REMATCH[1]}"
    return 0
  fi
  error "The latest $platform update on runtime $hash has no release version in its message ($message): check it by hand on EAS before publishing over it."
  return 1
}

SUMMARY="| Platform | Fingerprint | Binary | Latest OTA | Decision |
|---|---|---|---|---|"
FAILED=false
for PLATFORM in ios android; do
  if [ "$PLATFORM" == "ios" ]; then FINGERPRINT="${IOS_HASH:-}"; else FINGERPRINT="${ANDROID_HASH:-}"; fi
  [[ $FINGERPRINT =~ $HASH ]] || fail "Invalid $PLATFORM fingerprint '$FINGERPRINT': the fingerprint computation failed."

  LEDGER=$("$SCRIPTS/mobile-ledger.sh" list "$PLATFORM") || exit 1
  [ -n "$LEDGER" ] || echo "$PLATFORM: no binary in the stores yet"
  BINARY_VERSION=$(awk -v h="$FINGERPRINT" '$1 == h { print $2 }' <<< "$LEDGER" | sort -V | tail -1)
  NEWEST_VERSION=$(awk '{ print $2 }' <<< "$LEDGER" | sort -V | tail -1)
  NEWEST_RUNTIMES=$(awk -v v="$NEWEST_VERSION" '$2 == v { print $1 }' <<< "$LEDGER")

  LATEST_OTA=""
  if [ "$FORCE_NATIVE" != "none" ] && [ "$FORCE_NATIVE" != "both" ] && [ "$FORCE_NATIVE" != "$PLATFORM" ]; then
    echo "$PLATFORM: not asked for, left as it is"
    ACTION=skip
  elif [ "$FORCE_NATIVE" != "none" ]; then
    if older_than "$NEWEST_VERSION" "$TAG_VERSION"; then
      ACTION=native
    else
      echo "$PLATFORM: $NEWEST_VERSION is already the newest binary, nothing to rebuild"
      ACTION=skip
    fi
  elif [ -z "$BINARY_VERSION" ]; then
    if [ "$MAINTENANCE" == "true" ]; then
      error "$PLATFORM fingerprint $FINGERPRINT matches no binary in the stores, so no OTA can reach it. A maintenance release must leave native code untouched."
      ACTION=failed
    else
      ACTION=native
    fi
  elif [ "$MAINTENANCE" == "false" ] && ! grep -qxF "$FINGERPRINT" <<< "$NEWEST_RUNTIMES"; then
    echo "$PLATFORM: $FINGERPRINT is $BINARY_VERSION's runtime, not the newest binary's ($NEWEST_VERSION): an OTA would miss it and every new install"
    ACTION=native
  elif ! read_latest_ota "$PLATFORM" "$FINGERPRINT"; then
    ACTION=failed
  else
    NEWEST="$BINARY_VERSION"
    if [ -n "$LATEST_OTA" ] && older_than "$NEWEST" "$LATEST_OTA"; then NEWEST="$LATEST_OTA"; fi
    if older_than "$TAG_VERSION" "$NEWEST"; then
      error "$PLATFORM runtime $FINGERPRINT already runs $NEWEST: an OTA of $TAG_VERSION would downgrade every app on it."
      ACTION=failed
    elif [ "$TAG_VERSION" == "$NEWEST" ]; then
      echo "$PLATFORM: runtime $FINGERPRINT already runs $TAG_VERSION, nothing to publish"
      ACTION=skip
    else
      ACTION=ota
    fi
  fi

  echo "$PLATFORM: $FINGERPRINT -> $ACTION (binary: ${BINARY_VERSION:-none}, latest OTA: ${LATEST_OTA:-none})"
  SUMMARY+="
| $PLATFORM | \`$FINGERPRINT\` | ${BINARY_VERSION:-none} | ${LATEST_OTA:-none} | $ACTION |"
  if [ "$ACTION" == "failed" ]; then
    FAILED=true
  else
    echo "$PLATFORM=$ACTION" >> "$GITHUB_OUTPUT"
  fi
done

if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  printf '### Release %s (main: %s)\n\n%s\n' "$TAG_VERSION" "$MAIN_VERSION" "$SUMMARY" >> "$GITHUB_STEP_SUMMARY"
fi

if [ "$FAILED" == "true" ]; then exit 1; fi
