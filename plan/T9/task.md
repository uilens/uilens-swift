---
status: in progress
priority: P0
complexity: 5
readiness: 95%
agent: Claude Code / claude-opus-5-6
---

# T9. Prebuilt desktop, project onboarding and an alpha build

UILens Desktop must run without compiling UILens or the project's app. It builds and starts a small preview host of the project and talks to it over the protocol in [docs/architecture.md](../../docs/architecture.md).

Shared first: `UILensProtocol`, `uilens.json`, module stubs and the metric schema. Then [T9.1](../T9.1/task.md), [T9.2](../T9.2/task.md), [T9.3](../T9.3/task.md) in parallel with [T10](../T10/task.md).

Done when an installed alpha candidate connects to a clean sample package and an Xcode project, rebuilds only the host, recovers from failures, and removes cleanly. Publishing it needs the creator's word.

Check: the end-to-end script of T9.3 against the packaged app from a clean checkout.
