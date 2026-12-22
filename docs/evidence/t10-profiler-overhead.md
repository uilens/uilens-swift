# T10.1: accuracy and overhead of the profiler

Commit `db081f5`, release build of `UILensProfilerHarness`, 23 December 2026. Apple M3 Max, macOS 27.0.1 (26A434), Xcode 27.3, a 120 Hz display, screen unlocked, window visible. **The machine was not quiet**: other builds and simulators ran, with a load average between 25 and 200. Read the values as comparisons made under the same noise, not as the speed of a component.

## Against Instruments

`xcrun xctrace record --instrument 'Points of Interest' --instrument 'Core Animation Commits' --launch -- UILensProfilerHarness profile …`, for a fast SwiftUI story and an expensive layout (23 mounts each) and an interaction that blocks for 200 ms (11 times).

**Core Animation's own commits**, which the profiler has no part in: [`t10-profiler-core-animation.csv`](t10-profiler-core-animation.csv). `mount.commit` ends 0.018 to 0.033 ms after the nearest commit in 44 of 46 mounts (median 0.022 ms). The other two end 0.089 and 1.285 ms after it; the cause of the second is not known. Some mounts have a second commit within 5 ms after the first; the report names the first.

**The profiler's signposts**, a check of the arithmetic and the clock: [`t10-profiler-signposts.csv`](t10-profiler-signposts.csv), made with `scripts/compare-signposts.py`.

| Signpost minus report, ms | Lowest | Highest |
| --- | --- | --- |
| `mount.create`, `mount.layout`, `mount.ready` | -0.005 | 0.006 |
| `update.handler`, `update.layout` | -0.007 | 0.005 |
| `mount.commit`, `mount.frame`, `mount.teardown` | 0.014 | 17.050 |
| `update.commit`, `update.frame` | 0.014 | 8.781 |

The last two rows are expected: those signposts end when the profiler gets the main thread back, not at the moment it reports. The Core Animation comparison is the one that supports `mount.commit`. Nothing here checks `*.frame` against the window server or the GPU.

## Overhead

`UILensProfilerHarness overhead 20`: four rounds for each story, each with the profiler off and on in alternating order, 20 mounts a time. Both sides are timed by the same stopwatch outside the profiler, from the call that shows the story to `onGeometryChange` in it, and paced by display refreshes. CPU is the process's `getrusage` over the 20 mounts, divided by 20. Raw samples: [`t10-profiler-overhead.csv`](t10-profiler-overhead.csv), four processes one after another, the second and fourth with an attached trace. All times in ms.

| Story | Profiler | Trace | Mounts | Layout median | p5 | p95 | CPU per mount, median | min | max |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `app-kit--fast` | off | off | 160 | 4.95 | 1.42 | 9.52 | 3.85 | 3.27 | 5.24 |
| `app-kit--fast` | on | off | 160 | 1.48 | 1.13 | 2.40 | 3.96 | 3.39 | 4.63 |
| `app-kit--fast` | off | on | 160 | 8.28 | 1.42 | 9.55 | 3.84 | 3.29 | 5.20 |
| `app-kit--fast` | on | on | 160 | 1.56 | 1.15 | 2.33 | 4.20 | 3.38 | 5.55 |
| `swift-ui--expensive-layout` | off | off | 160 | 69.27 | 61.69 | 69.71 | 63.17 | 62.64 | 64.34 |
| `swift-ui--expensive-layout` | on | off | 160 | 61.79 | 61.53 | 62.07 | 63.24 | 62.89 | 64.75 |
| `swift-ui--expensive-layout` | off | on | 160 | 68.92 | 61.71 | 69.72 | 63.56 | 63.19 | 64.10 |
| `swift-ui--expensive-layout` | on | on | 160 | 61.66 | 61.31 | 62.83 | 63.46 | 63.27 | 64.45 |
| `swift-ui--fast` | off | off | 160 | 1.59 | 1.45 | 9.60 | 3.47 | 2.69 | 4.02 |
| `swift-ui--fast` | on | off | 160 | 1.58 | 1.40 | 2.47 | 3.38 | 3.07 | 3.96 |
| `swift-ui--fast` | off | on | 160 | 6.55 | 1.32 | 9.98 | 3.14 | 3.08 | 4.57 |
| `swift-ui--fast` | on | on | 160 | 1.73 | 1.27 | 3.23 | 3.78 | 3.30 | 5.02 |

The same binary again ten minutes later, without a trace: [`t10-profiler-overhead-repeat.csv`](t10-profiler-overhead-repeat.csv).

| Story | Layout median, off | on | CPU per mount, median, off | on |
| --- | --- | --- | --- | --- |
| `app-kit--fast` | 5.33 | 5.36 | 4.77 | 5.30 |
| `swift-ui--expensive-layout` | 65.53 | 65.74 | 63.07 | 63.46 |
| `swift-ui--fast` | 5.77 | 5.76 | 3.86 | 4.14 |

What this supports:

- **CPU.** Without a trace the difference of the medians is between -0.1 and 0.5 ms per mount; with one, between -0.1 and 0.6 ms. The rounds of one mode differ among themselves by more than that in the first set.
- **Layout time.** In the repeat, the medians with the profiler on and off are within 0.21 ms. In the first set "on" is not slower either, but its medians are up to 7.5 ms *lower*. That is not a gain: AppKit waited for another display cycle in one mode more often than in the other. The 5th percentiles, where it hardly waited, are within 0.4 ms.

## Limits

- **The wait for the display cycle is part of `mount.layout` and everything after it, and it is not stable.** The same story in the same binary had a median of 1.6 ms and, ten minutes later, 5.8 ms. A budget or a comparison across sessions should use `main.busy` or `process.cpu`.
- Overhead was measured for mounts on macOS only, not for `observe`, whose cost is one display-link callback and one memory reading per refresh, and not on iOS.
- Simulator timings say nothing about a device.
