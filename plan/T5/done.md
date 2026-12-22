# T5. Done

Not committed yet; the commit or PR is named here once the creator approves it.

## What was done

- **Probe** (`Sources/UILensTestProbe`): `TestSource` with two engines.
  - `SwiftPMTests` finds tests with `swift test list` and runs them with the Swift Testing JSON event stream. It also reads XCTest console lines. `--filter ^(ids)(/|$)` makes a run take exactly the tests it was asked for.
  - `XcodeTests` finds tests with `build-for-testing` plus `-enumerate-tests`, runs them with `-only-testing`, follows the console and settles results from the `.xcresult`.
  - `.stories(...)` attributes are read from the sources, so a story's tests are known without running them.
  - Under `uilens watch`, iOS tests run on a companion simulator of the same model and OS. `xcodebuild test` reinstalls the test host app, which closed the catalog and moved its data container.
- **`uilens test`**: one run with printed results and an exit status. It takes `--only`, `--story`, `--list`, `--record` and `--events`.
- **`uilens watch`** serves the Tests panel through files in `<state dir>/tests`, which works for a sandboxed iOS app too. Builds and test runs share one `BuildGate`. Each result line carries the build generation, so a later build makes it stale.
- **Tests panel** (`Sources/UILensManager/Tests{Model,Panel}.swift`):
  - a grouped tree with a combined status for each group;
  - Run story, Run all, double tap on a row, Re-run of the selected test, Cancel, find again, and an "Only this story" filter;
  - the states not run, queued, running, passed, failed, skipped and cancelled, with durations and stale marks;
  - details with the message, the run log, and Expected/Actual/Diff images (failed images come first) that can be enlarged;
  - the selected test persists in `manager.json`.
- **Snapshots**:
  - `UILensTesting` offers `StorySnapshots.verify(id, appearance:)` and `.stories(...)`.
  - `UILensGoldens` wraps pixel-diff's `SnapshotVerifier`: read-only unless recording, and a missing golden becomes a skip.
  - Goldens are keyed by platform, OS major version, idiom, appearance, scale, viewport and renderer.
  - macOS compares in the test process. iOS captures the image and the probe compares it on the Mac.
  - Only `--record` / `UILENS_RECORD=1` writes goldens.
  - Rendering is offscreen at a fixed scale with a settled run loop.
  - The goldens are in `Samples/DesignSystem/Goldens` (5 for macOS 27, 5 for iOS 27).
- **CI**: `ci/workflow.cue` produces `.github/workflows/ci.yml` through `scripts/gen-ci.sh`, with cue from mise.
  - The `generated` job fails when the YAML is out of date.
  - The `macos` job runs package tests, the sample tests through the probe, the isolation check and the reload e2e.
  - The `ios` job runs `scripts/ios-test.sh`.
  - All jobs run on free `macos-latest` runners and upload artifacts on failure.

## How it was checked

- `swift test`: 12 + 15 + 19 + 22 tests passed. They include the new probe tests (event stream, ids, tree, filter, `.stories` scanner, enumeration and result-bundle parsing, server request handling) and `TestsModelTests` (queued then finished, cancel, stale, a new session clears results, story filter).
- `swift run uilens test --package Samples/DesignSystem/Stories`: 14 passed. Without goldens the snapshot tests were skipped with the actual image. After `--record`, 5 passed three times in a row.
- `scripts/ios-test.sh` (iPhone Duo, iOS 27.1): 13 passed. `scripts/check-release-isolation.sh`: OK. `scripts/e2e-reload.sh`: OK.
- macOS on a temporary copy, with `DSCard` edited to uppercase its title:
  - `--only cardLight` started exactly one test, which failed with expected/actual/diff.
  - Through `uilens watch`, a request for the two card tests ran exactly those two; a re-run of `cardLight` ran one.
  - After the fix and rebuild the results were marked stale (`t5-stale` snapshot), and the re-run passed at the new generation.
  - Run all followed by Cancel ended at once, with no test processes left.
  - Evidence: `docs/evidence/t5-macos-failed-snapshot.png`.
- iOS on a temporary copy, with `BannerView` edited to uppercase its title:
  - With the catalog open on the simulator, Run all ran 13 tests on the companion simulator. Both banner snapshots failed with three images, and `xibLoadsAndTakesArgs` failed as it should.
  - Selecting `bannerLight` showed Failed, Re-run and Expected/Actual/Diff, and the story stayed in the preview (`docs/evidence/t5-ios-failed-snapshot.png`).
  - Re-run asked for and ran only `bannerLight`.
  - After the fix, the relaunched catalog showed the results as stale (`docs/evidence/t5-ios-stale.png`), and Re-run passed at generation 2.

## Not done

- The CI workflow has not run on GitHub yet: nothing is pushed. actionlint could not be installed here (sigstore unreachable); the YAML comes from `cue export`.
- No XCUITest drives the Tests panel: it needs a running `uilens watch`. The panel was driven by hand on the simulator, as recorded above.
- Swift Testing does not report warnings or attachments per test in its event stream, so the run log is per run.
