---
status: in progress
priority: P0
complexity: 5
readiness: 100%
agent: Claude Code / claude-opus-5-6
---

# T10.1. Measuring inside the host

`StoryProfiler`: mounts, arg changes, declared interactions and frames, with CPU, memory, stalls and signposts, by public API only.

Done when each metric is defined in `docs/profiling.md`, unsupported ones say so, cancellation and timeouts report what was collected, and the overhead with and without profiling is measured with raw samples.

Check: `swift test --filter UILensProfilerTests`, and a signpost trace compared with the reported intervals.

## Execution plan

1. `StoryScope.interaction` and `countBody`, metric ids in the schema, interaction names in the Apple index.
2. `ProfileSystem` (clock, run loop, display link, process counters) with a live and a scripted implementation; `ProfileRun` for the scenarios; `Recorder` for samples and signposts.
3. Fixture stories, a harness (`swift run UILensProfilerHarness`), scripted tests and tests in a real window.
4. Definitions in `docs/profiling.md`; a signpost trace against the report; overhead in `docs/evidence/t10-profiler-overhead.md`.
5. The same fixtures on an iOS simulator when it is free.
