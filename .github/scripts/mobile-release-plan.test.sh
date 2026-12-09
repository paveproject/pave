#!/usr/bin/env bash
# Tests for mobile-release-plan.sh, against a throwaway git remote, fake releases and a fake
# `bunx eas`.
# Run: .github/scripts/mobile-release-plan.test.sh
set -euo pipefail

SCRIPTS="$(cd "$(dirname "$0")" && pwd)"
PLAN="$SCRIPTS/mobile-release-plan.sh"
TMP=$(mktemp -d)
trap 'rm -rf -- "${TMP:?}"' EXIT
export RELEASES_DIR="$TMP/releases"
# binary <platform> <runtime> <version> [<tag prefix>]: records a binary on its release.
binary() { mkdir -p "$RELEASES_DIR/${4:-mobile@v}$3" && echo "$2" > "$RELEASES_DIR/${4:-mobile@v}$3/runtime-$1-$2.txt"; }

hash_of() { printf "$1%.0s" {1..40}; }
I7=$(hash_of c) A7=$(hash_of d) I8=$(hash_of a) A8=$(hash_of b) NEW=$(hash_of e)

git init -q --bare "$TMP/remote.git"
git clone -q "$TMP/remote.git" "$TMP/work" 2> /dev/null
cd "$TMP/work"
git checkout -q -b main
mkdir -p apps/mobile
echo '{"apps/mobile":"1.9.0"}' > .release-please-manifest.json
binary ios "$I7" 1.7.0
binary ios "$I8" 1.8.0
binary ios "$I7" 1.7.4
binary android "$A7" 1.7.0
binary android "$A8" 1.8.0
git add -A
git -c user.name=test -c user.email=test@example.com commit -qm init
git push -q origin main

# Fake `bunx eas update:list`: the latest update on runtime <hash> has the message in $OTA_<hash>.
mkdir "$TMP/bin"
cp "$SCRIPTS/test-helpers/gh" "$TMP/bin/gh"
cat > "$TMP/bin/bunx" << 'EOF'
#!/usr/bin/env bash
[ -n "${EAS_FAIL:-}" ] && exit 1
[ -n "${EAS_GARBAGE:-}" ] && { echo "$EAS_GARBAGE"; exit 0; }
while [ $# -gt 0 ]; do [ "$1" == "--runtime-version" ] && RUNTIME="$2"; shift; done
VAR="OTA_$RUNTIME"
if [ -z "${!VAR:-}" ]; then
  echo '{"name":"production","id":"N/A","currentPage":[]}'
else
  jq -n --arg m "\"${!VAR}\" (1 day ago by bot)" '{currentPage: [{message: $m, isRollBackToEmbedded: false}]}'
fi
EOF
chmod +x "$TMP/bin/bunx"

FAILURES=0
# expect <name> <exit code> <expected `ios= android=` outputs or error substring> -- <env...> -- <args...>
expect() {
  local name="$1" want_code="$2" want="$3"
  shift 4
  local envs=()
  while [ "$1" != "--" ]; do envs+=("$1"); shift; done
  shift
  : > "$TMP/output"
  local code=0 log
  log=$(cd apps/mobile && env PATH="$TMP/bin:$PATH" GITHUB_OUTPUT="$TMP/output" "${envs[@]}" "$PLAN" "$@" 2>&1) || code=$?
  local got
  got=$(tr '\n' ' ' < "$TMP/output" | sed 's/ $//')
  if [ "$code" != "$want_code" ] || { [ "$want_code" == 0 ] && [ "$got" != "$want" ]; } || { [ "$want_code" != 0 ] && [[ $log != *"$want"* ]]; }; then
    echo "FAIL: $name (exit $code, outputs '$got')"
    printf '    %s\n' "${log//$'\n'/$'\n'    }"
    FAILURES=$((FAILURES + 1))
  else
    echo "ok:   $name"
  fi
}

BOTH8=(IOS_HASH="$I8" ANDROID_HASH="$A8")
BOTH7=(IOS_HASH="$I7" ANDROID_HASH="$A7")

expect "main, JS only" 0 "ios=ota android=ota" -- "${BOTH8[@]}" -- 1.9.0 none
expect "main, iOS native change" 0 "ios=native android=ota" -- IOS_HASH="$NEW" ANDROID_HASH="$A8" -- 1.9.0 none
expect "main, force_native" 0 "ios=native android=native" -- "${BOTH8[@]}" -- 1.9.0 both
expect "main, force_native on iOS only" 0 "ios=native android=skip" -- "${BOTH8[@]}" -- 1.9.0 ios
expect "main, force_native on Android only" 0 "ios=skip android=native" -- "${BOTH8[@]}" -- 1.9.0 android
expect "invalid force_native" 1 "must be none, ios, android or both" -- "${BOTH8[@]}" -- 1.9.0 true
expect "tag newer than main" 1 "newer than main's 1.9.0" -- "${BOTH8[@]}" -- 1.9.1 none
expect "maintenance, JS only" 0 "ios=ota android=ota" -- "${BOTH7[@]}" -- 1.7.5 none
expect "maintenance below a refreshed binary" 1 "already runs 1.7.4" -- "${BOTH7[@]}" -- 1.7.3 none
expect "maintenance, native change" 1 "ios fingerprint $NEW matches no binary" -- IOS_HASH="$NEW" ANDROID_HASH="$A7" -- 1.7.1 none
expect "maintenance, force_native" 1 "can't go to the stores" -- "${BOTH7[@]}" -- 1.7.1 both
expect "maintenance, force_native on one platform" 1 "can't go to the stores" -- "${BOTH7[@]}" -- 1.7.1 android
expect "maintenance over its own line's OTA" 0 "ios=ota android=ota" -- "${BOTH8[@]}" "OTA_$I8=Release mobile@v1.8.1" -- 1.8.2 none
expect "maintenance over a newer OTA" 1 "already runs 1.9.0" -- "${BOTH8[@]}" "OTA_$I8=Release mobile@v1.9.0" -- 1.8.2 none
expect "old tag run again over a newer OTA" 1 "already runs 1.8.1" -- "${BOTH8[@]}" "OTA_$I8=Release mobile@v1.8.1" -- 1.8.0 none
expect "old tag run again, nothing newer" 0 "ios=skip android=skip" -- "${BOTH8[@]}" -- 1.8.0 none
expect "latest OTA without a version" 1 "has no release version" -- "${BOTH8[@]}" "OTA_$I8=Release main" -- 1.9.0 none
expect "main, fingerprint of an older binary" 0 "ios=native android=ota" -- IOS_HASH="$I7" ANDROID_HASH="$A8" -- 1.9.0 none
expect "PR into main, fingerprint of an older binary" 0 "ios=native android=ota" -- IOS_HASH="$I7" ANDROID_HASH="$A8" -- 1.10.0 none main
expect "run again after its OTA went out" 0 "ios=skip android=ota" -- "${BOTH8[@]}" "OTA_$I8=Release mobile@v1.9.0" -- 1.9.0 none
expect "EAS answers something else than JSON" 1 "Unexpected output from eas update:list" -- "${BOTH8[@]}" "EAS_GARBAGE=Error: missing appID" -- 1.9.0 none
expect "EAS answers JSON without updates" 1 "Unexpected output from eas update:list" -- "${BOTH8[@]}" 'EAS_GARBAGE={"foo":1}' -- 1.9.0 none
expect "EAS unreachable" 1 "Can't list the ios updates" -- "${BOTH8[@]}" EAS_FAIL=1 -- 1.9.0 none
expect "empty fingerprint" 1 "Invalid ios fingerprint ''" -- IOS_HASH= ANDROID_HASH="$A8" -- 1.9.0 none
expect "null fingerprint" 1 "Invalid ios fingerprint 'null'" -- IOS_HASH=null ANDROID_HASH="$A8" -- 1.9.0 none
expect "malformed version" 1 "isn't <major>.<minor>.<patch>" -- "${BOTH8[@]}" -- v1.9.0 none

expect "PR into main, next release" 0 "ios=ota android=ota" -- "${BOTH8[@]}" -- 1.10.0 none main
expect "PR into main, native change" 0 "ios=native android=ota" -- IOS_HASH="$NEW" ANDROID_HASH="$A8" -- 1.10.0 none main
expect "PR into maintenance, JS only" 0 "ios=ota android=ota" -- "${BOTH7[@]}" -- 1.7.5 none release/mobile-1.7.x
expect "PR into maintenance, native change" 1 "matches no binary" -- IOS_HASH="$NEW" ANDROID_HASH="$A7" -- 1.7.1 none release/mobile-1.7.x
expect "PR into maintenance, newer OTA" 1 "already runs 1.9.0" -- "${BOTH8[@]}" "OTA_$A8=Release mobile@v1.9.0" -- 1.8.1 none release/mobile-1.8.x
expect "PR version off the branch's line" 1 "doesn't belong on release/mobile-1.7.x" -- "${BOTH7[@]}" -- 1.8.1 none release/mobile-1.7.x
expect "PR into another branch" 1 "neither main nor" -- "${BOTH8[@]}" -- 1.9.0 none develop

I9=$(hash_of f)
binary ios "$I9" 1.9.0
expect "force_native when iOS already has this version's binary" 0 "ios=skip android=native" -- IOS_HASH="$I9" ANDROID_HASH="$A8" -- 1.9.0 both
expect "OTA to the previous binary's runtime" 0 "ios=native android=ota" -- "${BOTH8[@]}" -- 1.9.0 none
expect "run again after its native build" 0 "ios=skip android=ota" -- IOS_HASH="$I9" ANDROID_HASH="$A8" -- 1.9.0 none

# Two iOS binaries of 1.9.0 (a runtime fix rebuilt), the later one with a lower hash.
I9B=$(hash_of 0)
binary ios "$I9B" 1.9.0
expect "OTA onto any of the newest version's binaries" 0 "ios=ota android=ota" -- IOS_HASH="$I9B" ANDROID_HASH="$A8" -- 1.9.1 none main

# Only published mobile releases' runtime assets count.
I10=$(hash_of 1)
binary ios "$I10" 1.10.0
touch "$RELEASES_DIR/mobile@v1.10.0/.draft"
binary ios "$I10" 2.0.0 "web@v"
echo "build log" > "$RELEASES_DIR/mobile@v1.8.0/build.log"
echo "$I10" > "$RELEASES_DIR/mobile@v1.9.0/runtime-ios-$I10.txt.starter"
expect "drafts, other apps, other assets and cut-short uploads ignored" 0 "ios=native android=ota" -- IOS_HASH="$I10" ANDROID_HASH="$A8" -- 1.9.0 none
expect "GitHub unreachable" 1 "Can't list the GitHub releases" -- "${BOTH8[@]}" GH_FAIL=1 -- 1.9.0 none

touch "$RELEASES_DIR/mobile@v1.8.0/runtime-ios-garbage.txt"
expect "malformed binary record" 1 "Malformed binary record 'runtime-ios-garbage.txt'" -- "${BOTH8[@]}" -- 1.9.0 none

find "$RELEASES_DIR" -name 'runtime-ios-*' -delete
expect "first iOS binary" 0 "ios=native android=ota" -- "${BOTH8[@]}" -- 1.9.0 none
expect "maintenance before any iOS binary" 1 "ios fingerprint $I8 matches no binary" -- "${BOTH8[@]}" -- 1.8.1 none release/mobile-1.8.x
expect "force_native before any iOS binary" 0 "ios=native android=skip" -- "${BOTH8[@]}" -- 1.9.0 ios

if [ "$FAILURES" != 0 ]; then
  echo "$FAILURES test(s) failed"
  exit 1
fi
echo "All tests passed"
