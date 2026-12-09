#!/usr/bin/env bash
# The list of binaries that shipped to the stores, kept as assets of the mobile@v* GitHub releases:
# one `runtime-<platform>-<runtime>.txt` asset per binary, on the release of its version.
#
# Usage: mobile-ledger.sh list <platform>
#          Prints `<runtime> <version>` per binary of that platform, nothing before the first.
#        mobile-ledger.sh record <platform> <runtime> <version>
#          Attaches a binary to its version's release; does nothing if it's already there.
# Env:   GH_TOKEN  a token that can read the releases (and write them, to record)
# Run inside a checkout of the repository, so that gh knows which one.
set -euo pipefail

fail() { echo "::error::$*" >&2; exit 1; }

COMMAND="${1:-}"
PLATFORM="${2:-}"
[[ $PLATFORM =~ ^(ios|android)$ ]] || fail "Platform must be ios or android, not '$PLATFORM'."
PREFIX="runtime-$PLATFORM-"

case "$COMMAND" in
  list)
    # Releases of every app share the repository: keep mobile's, and this platform's assets.
    ASSETS=$(gh api --paginate 'repos/{owner}/{repo}/releases?per_page=100' --jq "
      .[] | select((.draft | not) and (.tag_name | startswith(\"mobile@v\"))) | .tag_name as \$tag
      | .assets[] | select(.state == \"uploaded\" and (.name | startswith(\"$PREFIX\")))
      | \"\(.name) \(\$tag)\"") || fail "Can't list the GitHub releases to read the $PLATFORM binaries."
    [ -n "$ASSETS" ] || exit 0
    while read -r NAME TAG; do
      if ! [[ $NAME =~ ^runtime-[a-z]+-([0-9a-f]{40})\.txt$ && $TAG =~ ^mobile@v([0-9]+\.[0-9]+\.[0-9]+)$ ]]; then
        fail "Malformed binary record '$NAME' on release '$TAG'."
      fi
      RUNTIME="${NAME#"$PREFIX"}"
      echo "${RUNTIME%.txt} ${TAG#mobile@v}"
    done <<< "$ASSETS"
    ;;

  record)
    RUNTIME="${3:-}" VERSION="${4:-}"
    [[ $RUNTIME =~ ^[0-9a-f]{40}$ ]] || fail "Invalid $PLATFORM runtime version '$RUNTIME'."
    [[ $VERSION =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "Invalid version '$VERSION'."
    TAG="mobile@v$VERSION"
    NAME="$PREFIX$RUNTIME.txt"

    for attempt in 1 2 3; do
      if ASSETS=$(gh release view "$TAG" --json assets --jq '.assets[] | select(.state == "uploaded") | .name'); then
        if grep -qxF "$NAME" <<< "$ASSETS"; then
          echo "$PLATFORM $RUNTIME $VERSION already recorded on $TAG"
          exit 0
        fi
        DIR=$(mktemp -d)
        echo "$RUNTIME" > "$DIR/$NAME"
        # --clobber: an earlier upload cut short leaves an asset of that name behind.
        if gh release upload "$TAG" "$DIR/$NAME" --clobber; then
          rm -rf -- "${DIR:?}"
          echo "Recorded $PLATFORM $RUNTIME on $TAG"
          exit 0
        fi
        rm -rf -- "${DIR:?}"
      fi
      echo "Can't record on $TAG (attempt $attempt/3), retrying..." >&2
      sleep $((attempt * ${RETRY_SECONDS:-5}))
    done
    fail "Couldn't record the $PLATFORM $RUNTIME binary on the $TAG release: OTA updates won't target it until it is. Run .github/scripts/mobile-ledger.sh record $PLATFORM $RUNTIME $VERSION by hand."
    ;;

  *)
    fail "Command must be list or record, not '$COMMAND'."
    ;;
esac
