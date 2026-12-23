---
status: in progress
priority: P0
complexity: 4
readiness: 0%
agent: Claude Code / claude-opus-5-6
---

# T10.2. Profiling panel, comparison and export

The Profiling tab, comparison of two reports, budgets, JSON and CSV export and `uilens profile`.

Done when every state (empty, running, no host, unsupported, crashed, cancelled) is clear, a missing metric is never shown as zero, and incomparable reports are flagged.

Check: `swift test --filter UILensProfileTests`, and panel renders in light and dark.
