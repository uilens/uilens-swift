---
status: in progress
priority: P1
complexity: 4
readiness: 100%
agent: Claude Code / claude-opus-5-5
---

# T5. Grouped tests, screenshot diffs and CI

Connect existing test frameworks through a thin adapter and show grouped results, artifacts and focused re-run.

## Done when

A selected failed test reveals expected/actual/diff, then only that test is re-run; independent macOS and simulator evidence.

## Execution plan

1. `UILensGoldens` (Foundation; pyrlyn/pixel-diff on macOS only):
   - a golden key per platform, renderer (source kind), OS family and major version, appearance, viewport and scale;
   - a comparator that writes `expected.png`, `actual.png` and `diff.png` to a fixed per-test artifact folder.
   - Recording happens only with `UILENS_RECORD=1` or `uilens test --record`. A missing golden for this platform is reported as skipped, never as a regression.
2. `UILensSnapshot`: `assertStorySnapshot` renders a registered story with pinned environment (appearance, locale, Dynamic Type, reduced motion, clock).
   - On macOS it compares in the test process.
   - On iOS it only captures; the probe compares the capture on the Mac.
3. `UILensTestProbe` (Foundation), a thin adapter that emits KMP `TestEvent`s:
   - SwiftPM: discovery through `swift test list`, runs through the Swift Testing event stream;
   - Xcode: `-enumerate-tests`, `-only-testing`, console progress, and xcresult as the final word.
   - Stable IDs are `Module.Suite/name()`, without the source location. Groups are suites and classes.
   - Artifacts are picked up from the per-test folder; cancel terminates the run.
4. `uilens test run` (one-shot, JSON lines, exit status for CI) and `uilens test serve` (for the panel, through files in the state directory: `tests/catalog.json`, `tests/request.json`, `tests/run-N.jsonl`, `tests/server.json`).
5. Tests panel in `UILensManager`:
   - grouped tree with every status, duration, log and artifacts;
   - run all, run the story's tests (by name convention), run selected, re-run one, cancel;
   - a result is marked stale when Mode B rebuilt after it;
   - a failed snapshot shows expected, actual and diff in the panel; the canvas is untouched.
6. Sample snapshot tests on macOS (Stories package) and iOS (catalog test bundle), with goldens in `Samples/DesignSystem/Goldens`.
7. CI: `ci/workflow.cue` exported to `.github/workflows/ci.yml` with cue from mise; a drift check; free macOS runner.
8. Verify on a temporary copy:
   - break a component; the snapshot fails with all three images;
   - the panel shows them (snapshot evidence);
   - re-running one test runs only that test;
   - the same on the simulator.

