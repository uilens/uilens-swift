---
status: in progress
priority: P0
complexity: 4
readiness: 100%
agent: Claude Code / claude-opus-5-6
---

# T10.2. Profiling panel, comparison and export

The Profiling tab, comparison of two reports, budgets, JSON and CSV export and `uilens profile`.

Done when every state (empty, running, no host, unsupported, crashed, cancelled) is clear, a missing metric is never shown as zero, and incomparable reports are flagged.

Check: `swift test --filter UILensProfileTests`, and panel renders in light and dark.

## Execution plan

1. `UILensProfile`: summary, comparison, budgets, JSON and CSV, scenario and argument parsing, one collector for the panel and the CLI. Checked by `ReportTests`.
2. `ProfilingClient.cancel()` and `HostChannel.cancelExchanges()`: a cancelled run still hands over its partial report.
3. `uilens profile`: the flow is `ProfileJob`, run in `ProfileJobTests` with a fake channel; the command only builds and launches.
4. Panel: `ProfilingModel` (`ProfilingModelTests`), `ProfilingPanel`, `ProfilingChart`, `ProfilingStatus`. Every state is drawn by `PanelRenderTests`.
5. Left for after T9.1, T9.2 and T10.1 are merged: a run of the panel and of the command against a real host.
