---
status: in progress
priority: P0
complexity: 5
readiness: 0%
agent: Claude Code / claude-opus-5-6
---

# T10.1. Measuring inside the host

`StoryProfiler`: mounts, arg changes, declared interactions and frames, with CPU, memory, stalls and signposts, by public API only.

Done when each metric is defined in `docs/profiling.md`, unsupported ones say so, cancellation and timeouts report what was collected, and the overhead with and without profiling is measured with raw samples.

Check: `swift test --filter UILensProfilerTests`, and a signpost trace compared with the reported intervals.
