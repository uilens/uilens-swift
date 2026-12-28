# T10.1. Done

Merged with [PR 5](https://github.com/uilens/uilens-swift/pull/5) and [PR 8](https://github.com/uilens/uilens-swift/pull/8).

## What was done

`StoryProfiler` measures mounts, arg changes, declared interactions and frames inside the host, with CPU, memory, stalls and signposts, by public API only. Metrics are defined in [profiling.md](../../docs/profiling.md); what cannot be observed is `unsupported` or `unavailable` with a reason. A cancelled or timed-out run reports what it collected.

## How it was checked

- `swift test --filter UILensProfilerTests`: scripted clocks, and SwiftUI and AppKit fixtures in a real window. The same with UIKit fixtures in the iOS 27.1 Simulator: 31 passed.
- Against Instruments' Core Animation commits, and the overhead with the profiler off and on, with raw samples: [t10-profiler-overhead.md](../../docs/evidence/t10-profiler-overhead.md).

## Not covered

- GPU time and body counts of views that do not call `countBody`: no public API.
- Overhead on iOS and of the frame scenario; physical devices; a quiet machine.
