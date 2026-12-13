---
status: in progress
priority: P0
complexity: 4
readiness: 100%
agent: Claude Code / claude-opus-5-5
---

# T4. Source-backed preview reload

Watch approved Swift and resource roots, rebuild the host, restore compatible story state and keep last-good preview during errors.

## Done when

A real code change appears at the same story ID; a failed build is recoverable and timings are measured.

## Execution plan

1. Move `ReloadStatus` to `UILensCore/Reload.swift` (the CLI must not link SwiftUI). Add `generation`, `hostPID`, `firstBuildMillis` and `paused`, and a host-to-watcher `ReloadControl` (pause, manual reload requests).
2. `UILensWatch` library (testable without a host):
   - path allowlist and extension filter that ignores build output;
   - a debounce coalescer that merges atomic-rename bursts;
   - a rebuild queue that holds at most one pending batch;
   - a diagnostics parser for `file:line:col: error:` lines;
   - SwiftPM and xcodebuild builders;
   - a macOS process host and a simulator host (`simctl install`/`launch`; status goes into the app container);
   - an FSEvents source.
3. `uilens` executable (`Sources/UILensCLI`): `uilens watch --package <dir> --product <name>` or `--project/--scheme/--simulator/--bundle-id`. Flags: `--root` (repeatable allowlist), `--state-dir` (default `.uilens`), `--debounce`, `--host-arg`.
4. Hosts:
   - flush the state file on SIGTERM so a relaunch loses nothing;
   - read `--reload-started` and record change-to-first-frame in the status line and `timings.jsonl`;
   - status-line Reload button and Auto toggle write `control.json`;
   - the stale banner keeps the last good preview on failure.
5. Verify:
   - unit tests in `Tests/UILensWatchTests`;
   - `scripts/e2e-reload.sh` on a temp copy of the repo: first build, an edit relaunches at the same story ID, a syntax error gives file:line diagnostics while the host keeps running, and the fix recovers; timings are printed;
   - one simulator run of the iOS path.
