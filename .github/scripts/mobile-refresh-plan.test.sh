#!/usr/bin/env bash
# Tests for mobile-refresh-plan.sh, against a throwaway repository with dated release tags and
# fake releases.
# Run: .github/scripts/mobile-refresh-plan.test.sh
set -euo pipefail

SCRIPTS="$(cd "$(dirname "$0")" && pwd)"
PLAN="$SCRIPTS/mobile-refresh-plan.sh"
TMP=$(mktemp -d)
trap 'rm -rf -- "${TMP:?}"' EXIT
export RELEASES_DIR="$TMP/releases" PATH="$SCRIPTS/test-helpers:$PATH"

DAY=86400
NOW=$((1800000000))
export NOW

cd "$TMP"
git init -q
git checkout -q -b main
mkdir -p apps/mobile
echo '{"apps/mobile":"0.0.1"}' > .release-please-manifest.json
git add -A
git -c user.name=test -c user.email=test@example.com commit -qm init

# release <version> <days ago>: commits main's manifest at that version, dated, and tags it.
release() {
  echo "{\"apps/mobile\":\"$1\"}" > .release-please-manifest.json
  git add -A
  GIT_COMMITTER_DATE="@$((NOW - $2 * DAY))" GIT_AUTHOR_DATE="@$((NOW - $2 * DAY))" \
    git -c user.name=test -c user.email=test@example.com commit -qm "release $1"
  git tag "mobile@v$1"
}
# binaries <ios versions> <android versions>: one binary per version, on its release.
binaries() {
  local v ios android
  ios=$(printf 'a%.0s' {1..40}) android=$(printf 'b%.0s' {1..40})
  rm -rf -- "${RELEASES_DIR:?}"
  for v in $1; do mkdir -p "$RELEASES_DIR/mobile@v$v" && touch "$RELEASES_DIR/mobile@v$v/runtime-ios-$ios.txt"; done
  for v in $2; do mkdir -p "$RELEASES_DIR/mobile@v$v" && touch "$RELEASES_DIR/mobile@v$v/runtime-android-$android.txt"; done
}

FAILURES=0
# expect <name> <exit code> <expected `version= platforms=` outputs or error substring> [min days]
expect() {
  local name="$1" want_code="$2" want="$3" days="${4:-14}"
  : > "$TMP/output"
  local code=0 log got
  log=$(GITHUB_OUTPUT="$TMP/output" "$PLAN" "$days" 2>&1) || code=$?
  got=$(tr '\n' ' ' < "$TMP/output" | sed 's/ $//')
  if [ "$code" != "$want_code" ] || { [ "$want_code" == 0 ] && [ "$got" != "$want" ]; } || { [ "$want_code" != 0 ] && [[ $log != *"$want"* ]]; }; then
    echo "FAIL: $name (exit $code, outputs '$got')"
    printf '    %s\n' "${log//$'\n'/$'\n'    }"
    FAILURES=$((FAILURES + 1))
  else
    echo "ok:   $name"
  fi
}

expect "nothing released yet" 0 "version=0.0.1 platforms=none"

binaries "1.7.2" "1.7.2"
release 1.7.2 40
expect "current version in the stores" 0 "version=1.7.2 platforms=none"

release 1.7.3 20
release 1.7.4 3
expect "OTA-only releases for 20 days" 0 "version=1.7.4 platforms=both"
expect "OTA-only releases for 20 days, 30 days asked" 0 "version=1.7.4 platforms=none" 30
expect "invalid min days" 1 "whole number" two

binaries "1.7.2 1.7.4" "1.7.2"
expect "iOS refreshed, Android behind" 0 "version=1.7.4 platforms=android"

binaries "1.7.4" "1.7.2 1.7.3"
expect "Android only misses a recent release" 0 "version=1.7.4 platforms=none"

binaries "1.7.2" "1.7.2"
echo '{"apps/mobile":"1.7.5"}' > .release-please-manifest.json
expect "current version not tagged yet" 1 "isn't tagged yet"

echo '{"apps/mobile":"1.7.4"}' > .release-please-manifest.json
binaries "" "1.7.2"
expect "no iOS binary yet" 0 "version=1.7.4 platforms=android"

binaries "1.7.2" "1.7.2"
GH_FAIL=1 expect "GitHub unreachable" 1 "Can't list the GitHub releases"

binaries "1.7.2" "1.7.2"
expect "min days 0" 0 "version=1.7.4 platforms=both" 0

# A patch tagged today off main's history doesn't reset the clock, though it's the lowest version
# above the stores' binary.
git checkout -q -b release/mobile-1.7.x mobile@v1.7.3
release 1.7.1 0
git checkout -q main
binaries "1.7.0" "1.7.0"
expect "tag off main's history ignored" 0 "version=1.7.4 platforms=both"

release 1.8.0 2
expect "recent release, older one pending" 0 "version=1.8.0 platforms=both"
binaries "1.7.4" "1.7.4"
expect "only a recent release pending" 0 "version=1.8.0 platforms=none"

if [ "$FAILURES" != 0 ]; then
  echo "$FAILURES test(s) failed"
  exit 1
fi
echo "All tests passed"
