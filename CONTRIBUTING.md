# Contributing to pave

## Pull requests

Pull requests are squashed: the squash commit takes the pull request's title as its subject and its
description as its body. Titles follow [Conventional Commits](https://www.conventionalcommits.org/),
checked on every pull request (`.github/workflows/pr-title.yml`); any scope, or none, is accepted.

## Versioning

Releases are cut by [Release Please](https://github.com/googleapis/release-please) from the commits
on `main`, and the version they carry is the one the mobile app ships. Only commits that touch
`apps/mobile/` count towards it: Release Please splits the history per package path.

The type in the pull request title decides the bump. Below `1.0.0`, `bump-minor-pre-major` and
`bump-patch-for-minor-pre-major` in `release-please-config.json` shift it down one level:

| Title                                      | Bump below 1.0.0            | Bump from 1.0.0 |
| ------------------------------------------ | --------------------------- | --------------- |
| `fix:`, `perf:`, `revert:`                 | patch -- `0.3.0` -> `0.3.1` | patch           |
| `feat:`                                    | patch -- `0.3.0` -> `0.3.1` | minor           |
| `feat!:`, or a `BREAKING CHANGE:` footer   | minor -- `0.3.0` -> `0.4.0` | major           |
| `chore:`, `ci:`, `docs:`, `refactor:`, ... | nothing is released         | nothing         |

`!` is only for a release that old builds can't work with, or shouldn't: an API contract they can no
longer honour, a forced update through the minimum-version gate.

To force an exact version, end the pull request description with a `Release-As:` footer:

```
Release-As: 1.0.0
```

## Shipping the mobile app

A `mobile@v*` tag starts `.github/workflows/mobile-router.yml`, which ships each platform one of two
ways, decided by the app's fingerprint (`runtimeVersion: { policy: 'fingerprint' }`):

| The fingerprint...                      | Release of main's version                | Older release (`release/mobile-*`) |
| --------------------------------------- | ---------------------------------------- | ---------------------------------- |
| matches the newest binary in the stores | OTA update, reaching those binaries only | OTA update, same                   |
| matches an older binary in the stores   | native build, store submission           | OTA update, same                   |
| matches none                            | native build, store submission           | fails -- nothing is shipped        |

A release is "older" when its version is below the one in `main`'s `.release-please-manifest.json`:
a patch from a maintenance branch, or an old tag run again. A release of main's version only goes
out as an OTA onto the newest binary: on an older one's runtime, it would miss the current binary
and every new install. Before the first binary of a platform, every release builds it.

Every binary that shipped is recorded on its version's GitHub release, as a
`runtime-<platform>-<runtime>.txt` asset: each successful native build attaches the runtime read
from the binary itself, once it is uploaded to the stores, with the workflow's own token
(`.github/scripts/mobile-ledger.sh`). Keep immutable releases off in the repository settings: they
would refuse an asset added after the release is published.

Uploads skip EAS Submit, whose queue can take hours: iOS goes to App Store Connect with `altool`
(`INFISICAL_APP_STORE_CONNECT_KEY_ID`, `_ISSUER_ID` and `_PRIVATE_KEY`, an App Manager API key),
Android to Google Play's production track through its API (`INFISICAL_GOOGLE_PLAY_PUBLISHER_B64`, a
base64 service account key allowed to release). Google Play only accepts API uploads once the app
exists in the Play Console and a first bundle was uploaded there by hand.

Running the router by hand on a tag with `force_native` (`ios`, `android` or `both`) builds those
platforms for the stores even when an OTA would do, and leaves the others alone. The build workflows
only run through the router.

A binary counts as shipped once it is submitted. If it never goes live (rejected, or never released
in App Store Connect), later JS-only releases still go to its runtime, which no user has: delete its
asset from the release, and the next release goes native again. A binary submitted by hand (EAS
Submit from a laptop) isn't recorded: record it with
`GH_TOKEN=$(gh auth token) .github/scripts/mobile-ledger.sh record <platform> <runtime> <version>`,
or OTA updates won't reach it.

An OTA never replaces a newer version: if the binary, or the latest update on its runtime, is already
past the release's version, the router fails for that platform; if it's already at that version
(the tag run again), there is nothing to ship. Releases run one at a time, in the order they started:
each run waits for the earlier ones, so it plans once their binaries are recorded. A run waits six
hours at most; past that it fails, and you run it again.

Never re-run a release from the Actions page: its plan may be stale, so the router refuses it. Run
Mobile Router again on the tag instead, and it plans again.

**Mobile Release Check** runs the same plan on every pull request into `release/mobile-*` and on
Release Please's pull request into `main`, so a release that would fail at tag time can't be merged;
into `main`, its summary shows which platforms will go to the stores. The router checks again at tag
time, since EAS can get a newer update in between.

Only a native build is reported to the API's version policy (`/internal/version-policy`). An OTA
leaves the binary, and the `x-app-version` it sends, as they were -- so after a `0.3.1` OTA, phones
still report `0.3.0`, and the stores go from `0.3.0` to whichever version next needs a binary.
Whether that version is breaking is judged per platform, against that platform's previous binary in
the stores: a breaking bump (major, or minor below `1.0.0`) or a breaking change in the API's
OpenAPI schema (`oasdiff`). So a break that went out by OTA protects nobody until the next binary,
and that binary then forces the update on every older one, even those already running the new JS.

OTA updates fix the apps already installed; new installs should start on the current version.
**Mobile Refresh Build** runs every Monday: on each platform where a release has been OTA-only for
14 days or more, it rebuilds the current version for the stores (`force_native`). The binary keeps
the runtime already out, so the next OTA reaches it and the older binaries alike.

### Patching a version that is already out

To fix `0.3.0` after `0.4.0` shipped:

1. Run **Start Mobile Maintenance Branch** with `0.3.0`. It creates `release/mobile-0.3.x` from the
   `mobile@v0.3.0` tag, with `main`'s `.github/` on top -- a tag runs the workflows as they are at the
   tagged commit. Release Please only cuts patches there, even from a `feat:` commit.
2. Open a `fix(mobile): ...` pull request against `release/mobile-0.3.x`, and merge it once Mobile
   Release Check passes.
3. Release Please opens `0.3.1` on that branch; merging it tags `mobile@v0.3.1`, and the router sends
   it as an OTA to the `0.3.0` binaries only. It fails instead if the fix touched native code, or if a
   newer release already went out as an OTA on the same runtime: patch that newer version then.
4. Bring the fix to `main` too, for the next release there.

Only the latest patch of a line can be patched: after `0.3.2`, no version is left to patch `0.3.1`'s
binaries with. Fix `0.3.2` instead, and move older binaries to the stores with the version policy.

An app that never applies the OTA keeps running the flaw. To shut it out, mark the first store
version that contains the fix as breaking in the version policy, which forces every older binary to
update from the stores.
