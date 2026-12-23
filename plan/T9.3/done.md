# T9.3. Done

Merged with [PR 3](https://github.com/uilens/uilens-swift/pull/3) and [PR 8](https://github.com/uilens/uilens-swift/pull/8).

## What was done

- `scripts/package-app.sh` builds `UILens.app` for Apple silicon with the desktop, the command and the SDK, and writes a ZIP and its checksum. The signature is ad hoc; [install.md](../../docs/install.md) says what macOS shows because of that and how to remove everything.
- `scripts/check-sdk.sh` builds the shipped SDK with the network blocked and empty caches.
- `scripts/e2e-desktop.sh` takes the ZIP through installation, connection, builds, edits, failures, a profile, tests, release isolation and removal.
- The *Alpha candidate* workflow builds and tests a candidate from `ci/alpha.cue`. It publishes nothing.

## How it was checked

- All 14 stages of `scripts/e2e-desktop.sh --require-all`, on the ZIP of a clean clone and again after the review fixes.
- The `desktop` job of CI runs the same scripts on the hosted runner.

## Not covered

- Signing with a Developer ID, notarization and a DMG.
- The Gatekeeper message of a downloaded copy was not seen; install.md describes it from Apple's documentation.
- Publication: it needs the creator's word and a licence for the repository.
