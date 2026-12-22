# T4 closing report

## What was done

- `uilens watch` (`Sources/UILensCLI`), backed by the Foundation-only `UILensWatch` library:
  - FSEvents on the `--root` allowlist, for `.swift`, `.xib`, `.storyboard`, `*.xcassets` and `*tokens.json`. Build output, `.git` and editor scratch files are ignored.
  - Debounced saves; atomic renames collapse into one entry.
  - A rebuild queue with at most one waiting batch.
  - `swift build` for the macOS catalog, `xcodebuild` plus `simctl install`/`launch` for the iOS catalog.
  - Restart only: new code reaches the host by relaunching it.
- `ReloadStatus`, `ReloadControl` and `ReloadTiming` live in `UILensCore/Reload.swift`. `status.json`, `control.json` and `timings.jsonl` sit next to `manager.json` in the host's state directory (on iOS, the app's data container, resolved again after every install because `simctl install` moves it).
- Hosts:
  - flush the debounced state on SIGTERM;
  - read `--reload-started` and record change-to-preview on the first frame of the restored story;
  - the status line has **Auto** (watch opt-out) and **Reload** (manual rebuild);
  - a failed build shows the stale banner with file:line over the last good preview.
- Diagnostics are parsed from both the swiftc format and SwiftPM's new build system format (`error: /path:line:col message`).
- Phone layout: the status line scrolls instead of truncating.

Not committed; no PR yet.

## How it was checked

- `swift test`: 49 passed, 12 of them in `UILensWatchTests`:
  - filter, coalescer, queue, both diagnostic formats, status decoding;
  - the watcher with a fake build and host (a failure keeps the host and recovers; pause and manual reload through `control.json`);
  - 20 parallel real commands finish.
- `swift test --package-path Samples/DesignSystem/Stories`: 9 passed. `scripts/check-release-isolation.sh`: OK for both kits.
- `scripts/e2e-reload.sh docs/evidence` on a temporary copy of the repository passed:
  - cold first build about 12 s;
  - editing `DSCard.swift` relaunched the host at `design-system/card--default`, with a build of about 3 s and change to preview of about 5.5 s;
  - a syntax error was reported as `DSCard.swift:34:13`, and the same host kept running;
  - the fix recovered.
  - Evidence: `t4-before.png`, `t4-after.png`, `t4-stale.png`.
- iOS on the iPhone Duo simulator, on a temporary copy:
  - editing `BannerView.swift` relaunched the app at the restored story, with change to preview of about 4–5 s;
  - a syntax error was reported as `BannerView.swift:31:13`, and the app kept running;
  - the fix recovered;
  - Reload and Auto tapped in the app worked: a manual rebuild, then a pause that held a save until resume.
  - Evidence: `t4-ios-reloaded.png`.
- `xcodebuild test` of the iOS catalog: 7 unit tests and the UI test passed on the final code.

## Bugs found and fixed on the way

- `Process.waitUntilExit` on a concurrency thread can wait forever after the child exits. Replaced with `terminationHandler`.
- `dispatchMain()` serves the main queue off the main thread, which tripped the main-actor checks in the CLI. Replaced with the main run loop.
- The simulator data container moves on every install. The watcher now resolves it again after each relaunch.

## Not covered

- An arg change to its first frame is measured and shown in the status line (Mode A, since T1), but not written to `timings.jsonl`.
- No CI job runs `e2e-reload.sh` yet (CI is T5).
