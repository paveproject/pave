#!/usr/bin/env bash
# Tests for mobile-ledger.sh, against fake releases.
# Run: .github/scripts/mobile-ledger.test.sh
set -euo pipefail

SCRIPTS="$(cd "$(dirname "$0")" && pwd)"
LEDGER="$SCRIPTS/mobile-ledger.sh"
TMP=$(mktemp -d)
trap 'rm -rf -- "${TMP:?}"' EXIT
export RELEASES_DIR="$TMP/releases" PATH="$SCRIPTS/test-helpers:$PATH" RETRY_SECONDS=0

hash_of() { printf "$1%.0s" {1..40}; }
I7=$(hash_of a) I8=$(hash_of b) A8=$(hash_of c)
mkdir -p "$RELEASES_DIR/mobile@v1.7.0" "$RELEASES_DIR/mobile@v1.8.0" "$RELEASES_DIR/mobile@v1.8.1"
echo "$I7" > "$RELEASES_DIR/mobile@v1.7.0/runtime-ios-$I7.txt"
echo "$A8" > "$RELEASES_DIR/mobile@v1.8.0/runtime-android-$A8.txt"

FAILURES=0
# expect <name> <exit code> <expected stdout, or error substring> -- <env...> -- <args...>
expect() {
  local name="$1" want_code="$2" want="$3"
  shift 4
  local envs=()
  while [ "$1" != "--" ]; do envs+=("$1"); shift; done
  shift
  local code=0 out
  out=$(env "${envs[@]}" "$LEDGER" "$@" 2> "$TMP/err") || code=$?
  local err
  err=$(cat "$TMP/err")
  if [ "$code" != "$want_code" ] || { [ "$want_code" == 0 ] && [ "$out" != "$want" ]; } || { [ "$want_code" != 0 ] && [[ $err != *"$want"* ]]; }; then
    echo "FAIL: $name (exit $code)"
    printf '    %s\n' "${out//$'\n'/$'\n'    }" "${err//$'\n'/$'\n'    }"
    FAILURES=$((FAILURES + 1))
  else
    echo "ok:   $name"
  fi
}
# assets <tag>: that release's asset files, space-separated.
assets() { find "$RELEASES_DIR/$1" -type f -exec basename {} \; | sort | tr '\n' ' ' | sed 's/ $//'; }
check() {
  if [ "$2" == "$3" ]; then echo "ok:   $1"; else echo "FAIL: $1 (got '$2', want '$3')"; FAILURES=$((FAILURES + 1)); fi
}

expect "list one platform" 0 "$I7 1.7.0" -- -- list ios
expect "record a new binary" 0 "Recorded ios $I8 on mobile@v1.8.0" -- -- record ios "$I8" 1.8.0
check "asset uploaded with its runtime" "$(cat "$RELEASES_DIR/mobile@v1.8.0/runtime-ios-$I8.txt")" "$I8"
expect "listed after recording" 0 "$I7 1.7.0
$I8 1.8.0" -- -- list ios
expect "record it again" 0 "ios $I8 1.8.0 already recorded on mobile@v1.8.0" -- -- record ios "$I8" 1.8.0
check "no second asset" "$(assets mobile@v1.8.0)" "runtime-android-$A8.txt runtime-ios-$I8.txt"
expect "second runtime of a version" 0 "Recorded ios $I7 on mobile@v1.8.0" -- -- record ios "$I7" 1.8.0

echo "$I8" > "$RELEASES_DIR/mobile@v1.8.1/runtime-ios-$I8.txt.starter"
expect "upload cut short isn't listed" 0 "$I7 1.7.0
$I7 1.8.0
$I8 1.8.0" -- -- list ios
expect "upload cut short is replaced" 0 "Recorded ios $I8 on mobile@v1.8.1" -- -- record ios "$I8" 1.8.1
check "cut-short asset gone" "$(assets mobile@v1.8.1)" "runtime-ios-$I8.txt"

expect "no release for the version" 1 "Couldn't record the ios $I8 binary on the mobile@v1.9.0 release" -- -- record ios "$I8" 1.9.0
expect "upload fails" 1 "Couldn't record the android $A8 binary on the mobile@v1.8.1 release" -- GH_UPLOAD_FAIL=1 -- record android "$A8" 1.8.1
expect "GitHub unreachable" 1 "Can't list the GitHub releases" -- GH_FAIL=1 -- list ios
expect "nothing recorded yet" 0 "" -- RELEASES_DIR="$TMP/none" -- list android
expect "invalid platform" 1 "Platform must be ios or android" -- -- list web
expect "invalid runtime" 1 "Invalid ios runtime version 'abc'" -- -- record ios abc 1.8.0
expect "invalid version" 1 "Invalid version 'v1.8.0'" -- -- record ios "$I8" v1.8.0
expect "invalid command" 1 "Command must be list or record" -- -- delete ios

if [ "$FAILURES" != 0 ]; then
  echo "$FAILURES test(s) failed"
  exit 1
fi
echo "All tests passed"
