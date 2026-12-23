# Profiling

A profile runs inside the preview host, in the real preview window, through public Apple API only. The report schema is `Sources/UILensProtocol/Profiling.swift`; it keeps every raw sample, and each series carries its definition and how far it can be trusted.

Build and relaunch times are not render times and are not in a report.

## Scenarios

| Scenario | One iteration |
| --- | --- |
| `mount` | New instance, show, first frame, remove |
| `arg-change` | One arg gets the next value of the list that differs from the current one, on a story mounted once |
| `interaction` | One call of an interaction the story declares, on a story mounted once |
| `observe` | The mounted story is left alone for the given time |

Warm-up iterations are in the report, marked `warmup`, and stay out of summaries. The first iteration is `cold` only if this process has not shown the story before; the host reports what it showed outside a profile with `StoryProfiler.noteShown`. One run at a time per process; a second one is refused as `busy`.

A run that is cancelled, times out or fails returns the samples it has, with the outcome and the reason. Samples of the interrupted iteration that were already complete stay. Neither cancelling nor the timeout can interrupt a story that blocks the main thread; the run ends when the story gives it back. A report holds about 120,000 samples; a longer run ends as `failed` with what it has.

## What a story declares

```swift
Story("Default") { s in
    let model = Model()
    s.interaction("expand", watch: .milliseconds(400)) { model.isExpanded.toggle() }
    return swiftUI {
        let _ = s.countBody()
        Card(isExpanded: model.isExpanded)
    }
}
```

`watch` is how long frames are watched after the interaction, for the animation it starts. `countBody()` counts the closure it stands in, not the bodies of the views inside; nothing public reports those. The names of a story's interactions are in `apple-index.json`.

## Two different ends

- **Commit.** The first run-loop boundary after the window was laid out with the change. A probe, an empty last subview of the window's content, takes part in that layout pass. UIKit repeats the pass for views added during it, and the probe follows it up to eight times. This is a run-loop approximation: Core Animation has handed the layer tree over by then. Waiting only for the end of the current run-loop turn would be wrong on macOS, where AppKit can lay out in a later display cycle.
- **Displayed frame.** The timestamp of the first display-link refresh at or after the commit. This is display timing.

Neither is a GPU timestamp. The window server or the GPU may show the frame one or more refreshes later, and nothing public tells the process when.

## Metrics

Quality: **M** measured, **E** estimated (the report says why). A metric that was not observed is `unsupported` or `unavailable` with a reason, never zero.

| Metric | Unit | Start | End, or what is counted | Quality |
| --- | --- | --- | --- | --- |
| `mount.create` | ms | Asking the host for an instance | It returns. Story body and args; native views are made during the mount | M |
| `mount.layout` | ms | The call that shows the story | End of the window's first layout pass with it, native subviews included | M |
| `mount.commit` | ms | same | Commit | E |
| `mount.frame` | ms | same | Displayed frame | E |
| `mount.ready` | ms | same | First main-queue turn after the commit, the earliest moment an input event could be taken. Work the story starts later is not waited for | E |
| `mount.teardown` | ms | The call that removes the story | The main thread is back in its run loop: views taken out and freed. The empty window is drawn later | M |
| `update.handler` | ms | Setting the arg or calling the interaction | That call returns | M |
| `update.layout` | ms | same | End of the window's next layout pass | M |
| `update.commit` | ms | same | Commit | E |
| `update.frame` | ms | same | Displayed frame | E |
| `frames.interval` | ms | A display-link callback's timestamp | The next one's; one sample per interval | M |
| `frames.rate` | fps | | Callbacks per second of the watched time | M |
| `frames.dropped` | count | | Refreshes that passed between two callbacks beyond the one that was due. A callback is late when it comes more than half a refresh after the due time | E |
| `frames.hitch` | ms | | Sum over late callbacks of due time to actual time | E |
| `main.longest-turn` | ms | | Longest stretch in which the main thread did not get back to its run loop | M |
| `main.busy` | ms | | Sum of all stretches in which the main thread was not asleep in its run loop | M |
| `main.stalls` | count | | Turns of 50 ms or longer; each is also a span | M |
| `process.cpu` | ms | Iteration start | Iteration end; user and system time of all threads, `getrusage` | M |
| `process.footprint` | bytes | | Physical footprint at the end of the iteration, `task_info` with `TASK_VM_INFO` | M |
| `process.footprint.peak` | bytes | | Highest footprint sampled at every step and display refresh | E |
| `process.footprint.delta` | bytes | Iteration start | Iteration end; can be negative | M |
| `layout.passes` | count | | Layout passes of the view that hosts the story. macOS only, and only if the host's view is `LayoutReporting`, as UILens Desktop's is | M |
| `swiftui.body` | count | | Calls of `countBody()` | M |
| `display.passes` | count | | Always `unsupported`: Core Animation draws each layer on its own and tells no container | |

`frames.*` belong to `observe` and to interactions with a `watch` time.

## Reading the numbers

- **Waiting is in the times.** AppKit lays out in a display cycle, so `mount.layout` and what follows contain up to about one refresh of waiting. How long it waits depends on the state of the machine: the same build had a median of 1.6 ms and, minutes later, 5.8 ms. For budgets and for comparisons across sessions use `main.busy` or `process.cpu`; there is no waiting in them.
- **Phase.** Every iteration but the first starts right after a display refresh, so `*.frame` values gather near whole refresh periods. A real event comes at any moment of a refresh. In a window that cannot be seen there is no refresh to start from.
- **Process-wide.** CPU and memory belong to the preview host, with everything else that runs in it. They are never the cost of one view.
- **Main thread only.** Frame metrics see refreshes the main thread missed. Core Animation runs its own animations in the render server, which goes on while the main thread is blocked, and frames the GPU finishes late are not seen.
- **50 ms** is three refreshes at 60 Hz: ordinary work stays below it, an animation visibly stops above it. The threshold is UILens's own, not Apple's.
- **Hidden windows** get no frame values: a covered window, a locked screen or a sleeping display makes `*.frame` and `frames.*` `unavailable`. The rest is still measured.
- **iOS.** The display link runs at the rate the system gives an app by default, which may be below the display's maximum.
- **Debug builds** are slower than release builds; the report records which one it was.

## In Instruments

Every interval is an `OSSignposter` interval in the subsystem `UILens`, category Points of Interest, so the Points of Interest track shows it without setup: `iteration`, and the names of the `mount.*` and `update.*` metrics. The end message carries the reported value. The signposts of commits and frames end when the profiler gets the main thread back, usually less than 1 ms and sometimes a refresh or two after the moment it reports; the value in the message is the reported one.

Overhead of the profiler: [evidence](evidence/t10-profiler-overhead.md).

## For a preview host

- Give `StoryProfiler` a `ProfileSurface` on the real preview window. `hostView` may appear in a later run-loop turn than `mount`.
- Mount in `StoryContainerView`, or make your own hosting view `LayoutReporting`, to get `layout.passes`.
- Call `StoryProfiler.noteShown` when a story is shown outside a profile.
- The run leaves the surface empty; show the selected story again afterwards.

## The harness

```sh
swift run -c release UILensProfilerHarness profile fixtures/swift-ui--fast mount 20 3
swift run -c release UILensProfilerHarness overhead 50
```

It profiles the fixtures of the profiler's tests in a real application and prints the report as JSON, or raw overhead samples as CSV. Both open a small window that does not take the focus; `overhead` needs an unlocked screen. `scripts/compare-signposts.py` compares a report with a trace of the same run.

The tests on macOS check frames in this harness, because a window of a test process never counts as visible. On iOS they run in an application: `Tests/UILensProfilerIOS/project.yml` says how.

## Panel

The Profiling tab measures the selected story, with its current args and environment, in the connected preview host.

- **Setup**: scenario (mount, arg change, interaction, observe), warm-up and measured iterations, timeout, label. For an arg change, type the values to alternate, separated by commas. For an interaction, choose one that the story declares with `s.interaction("name") { … }`.
- **Start** (⌘↩) and **Stop** (⌘.). A stopped run keeps what was measured and is marked cancelled.
- **Metrics**: p50, p95, minimum, maximum and interquartile range (IQR, p75 − p25) of the measured warm iterations. Warm-up and cold samples are left out of these numbers, in budgets and comparisons too, but drawn in the chart: measured samples as dots, warm-up as rings, cold as diamonds. Without a warm-up the first iteration of a fresh host is the cold start, so measure at least two. Open a metric for its chart, definition, mean and standard deviation.
- A metric that could not be measured says "Unknown" and why. It is never shown as 0.
- **Stalls**: the 50 longest; the export has all of them.
- **Export**: the JSON report as it is, or CSV.
- **Open Instruments** only starts Instruments. There is no public API to attach it to a process, so do that there: choose the Time Profiler template, attach to the preview host, record, then press Start in the panel. The intervals of the run show in the Points of Interest track of that template (subsystem `UILens`); there is no instrument to add.

When a run fails or the host stops, the report before it stays on screen, marked "Earlier run".

## Comparison

Keep a run as the baseline, or open a saved JSON report. For every metric UILens shows both medians, the difference and the difference in percent (none when the baseline is 0).

A change is **beyond the spread** when |median₂ − median₁| is larger than the IQR of the first run *and* larger than that of the second. Otherwise it is within the spread. Below 5 measured samples in either run there is no verdict. This is a rule of thumb for noise, not a significance test: repeat both runs before you act on it, and between sessions trust `main.busy` and `process.cpu` more than the times with a refresh in them.

Two series are compared only when metric, unit and definition are the same. UILens warns when the runs differ in story, args, environment, scenario, warm-up, target, platform, OS version, device, configuration, UILens version, protocol or toolchain, when a toolchain was not recorded, and when a run did not complete. A different commit is not a warning: that is what a comparison is for.

## Budgets

A budget file limits one statistic of one metric for a story or for a title group. It is separate from the render budget of `uilens test`. There are no default budgets.

```json
{
  "schemaVersion": 1,
  "budgets": [
    { "story": "design-system/card--default", "metric": "main.busy", "statistic": "p50", "limit": 12 },
    { "title": "Design System", "metric": "process.footprint", "statistic": "max", "limit": 104857600 }
  ]
}
```

- `story` is a story id; `title` is a title path and covers everything below it. A budget has exactly one of them.
- `statistic` is `p50`, `p95`, `mean`, `min` or `max` of the measured warm samples.
- `limit` is in the unit of the metric: milliseconds, bytes, count, percent or frames per second. It is a ceiling, and a floor for frames per second.
- A budget whose metric was not measured is not met.

Times from `mount.layout` on contain waiting for a display refresh, so limit `main.busy` or `process.cpu` instead ([why](#reading-the-numbers)). Every limit still depends on the machine. Use them on one machine that you know, not as a general CI gate.

## Command line

```
uilens profile --story design-system/card--default --output report.json \
  --scenario arg-change:selected=false,true --warmup 3 --repeat 20 --timeout 60000 \
  --csv samples.csv --compare before.json --budget budgets.json --release
```

It reads `uilens.json`, builds and starts the preview host, profiles one story and stops the host. `uilens profile --help` lists every option.

| Exit code | Meaning |
| --- | --- |
| 0 | Done |
| 1 | The build or the run failed, or, with `--budget`, a budget is exceeded or could not be checked |
| 64 | Wrong usage, such as an unknown story, arg or scenario, or a file that cannot be read |
| 130 | Cancelled |

Only `--budget` can fail a completed run. When the file has no budget for the story, the command says so on standard error and exits with 0. Ctrl-C asks the host to stop, waits up to 5 seconds for what it measured and writes that report, marked cancelled. A second Ctrl-C quits at once.

## Files

- **JSON** is the `ProfileReport` with every raw sample. A file with another `schemaVersion`, larger than 128 MB or with the same metric twice is refused; unknown keys are ignored and unknown metrics are shown like any other.
- **CSV** has one row per raw sample (RFC 4180, CRLF). A metric without samples has no rows. Text that a spreadsheet would run as a formula gets a leading apostrophe.
