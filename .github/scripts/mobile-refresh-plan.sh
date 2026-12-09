#!/usr/bin/env bash
# Decides which platforms need a refresh build: a native build of the current version, with the
# runtime already in the stores, so new installs start on it instead of downloading OTA updates.
# A platform needs one when a release has been OTA-only there for at least <min days>.
#
# Usage: mobile-refresh-plan.sh <min days>
# Run at the root of a main checkout with its tags, with GH_TOKEN reading the releases. Writes
# `version=` and `platforms=` (none, ios, android or both) to $GITHUB_OUTPUT.
set -euo pipefail

MIN_DAYS="$1"
NOW="${NOW:-$(date +%s)}"
SEMVER='^[0-9]+\.[0-9]+\.[0-9]+$'
SCRIPTS="$(cd "$(dirname "$0")" && pwd)"

fail() { echo "::error::$*"; exit 1; }
older_than() { [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -1)" == "$1" ]; }

[[ $MIN_DAYS =~ ^[0-9]+$ ]] || fail "Min days must be a whole number, not '$MIN_DAYS'."
VERSION=$(jq -r '."apps/mobile" // empty' .release-please-manifest.json)
[[ $VERSION =~ $SEMVER ]] || fail "Can't read the mobile version from .release-please-manifest.json (got '$VERSION')."

# Main's releases only: a maintenance patch doesn't make the stores' binary any staler.
RELEASES=$(git tag -l 'mobile@v*' --merged HEAD | sed 's/^mobile@v//' | { grep -E "$SEMVER" || true; } | sort -V)

REFRESH=()
for PLATFORM in ios android; do
  LEDGER=$("$SCRIPTS/mobile-ledger.sh" list "$PLATFORM") || exit 1
  NATIVE=$(awk '{ print $2 }' <<< "$LEDGER" | sort -V | tail -1)
  if [ -z "$NATIVE" ]; then
    echo "$PLATFORM: nothing in the stores yet, a release ships the first binary"
    continue
  fi

  if ! older_than "$NATIVE" "$VERSION"; then
    echo "$PLATFORM: $NATIVE is in the stores, up to date"
    continue
  fi

  # The oldest release the stores' binary misses: new installs have lacked it since then.
  FIRST="" FIRST_TIME=""
  while read -r RELEASE; do
    older_than "$NATIVE" "$RELEASE" || continue
    TIME=$(git log -1 --format=%ct "mobile@v$RELEASE")
    if [ -z "$FIRST_TIME" ] || [ "$TIME" -lt "$FIRST_TIME" ]; then FIRST="$RELEASE" FIRST_TIME="$TIME"; fi
  done <<< "$RELEASES"
  DAYS=$(( (NOW - FIRST_TIME) / 86400 ))

  if [ "$DAYS" -ge "$MIN_DAYS" ]; then
    echo "$PLATFORM: $NATIVE is in the stores, $FIRST came $DAYS days ago -> refresh build of $VERSION"
    REFRESH+=("$PLATFORM")
  else
    echo "$PLATFORM: $NATIVE is in the stores, $FIRST came $DAYS days ago -> wait until $MIN_DAYS"
  fi
done

case "${REFRESH[*]:-}" in
  "") PLATFORMS=none ;;
  "ios android") PLATFORMS=both ;;
  *) PLATFORMS="${REFRESH[0]}" ;;
esac
echo "Refresh: $PLATFORMS"
if [ "$PLATFORMS" != "none" ] && ! git rev-parse -q --verify "refs/tags/mobile@v$VERSION" > /dev/null; then
  fail "$VERSION isn't tagged yet."
fi
echo "version=$VERSION" >> "$GITHUB_OUTPUT"
echo "platforms=$PLATFORMS" >> "$GITHUB_OUTPUT"
