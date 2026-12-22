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
| `layout.passes` | count | | Layout passes of the host's `StoryContainerView`. macOS only, and only if the host mounts in one | M |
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
- Mount in `StoryContainerView` to get `layout.passes`.
- Call `StoryProfiler.noteShown` when a story is shown outside a profile.
- The run leaves the surface empty; show the selected story again afterwards.

## The harness

```sh
swift run -c release UILensProfilerHarness profile fixtures/swift-ui--fast mount 20 3
swift run -c release UILensProfilerHarness overhead 50
```

It profiles the fixtures of the profiler's tests in a real application and prints the report as JSON, or raw overhead samples as CSV. Both open a small window that does not take the focus; `overhead` needs an unlocked screen. `scripts/compare-signposts.py` compares a report with a trace of the same run.

The tests on macOS check frames in this harness, because a window of a test process never counts as visible. On iOS they run in an application: `Tests/UILensProfilerIOS/project.yml` says how.
