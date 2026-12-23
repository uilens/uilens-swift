---
status: in progress
priority: P0
complexity: 5
readiness: 100%
agent: Claude Code / claude-opus-5-6
---

# T9.1. Desktop and preview host

The desktop application, the host scene and the connection between them.

Done when stories of a separately built host show in the desktop; args, environment, actions and stills work live; the desktop survives a host crash, a failed build and a relaunch with the story and its state kept; several projects stay apart; wrong tokens, foreign versions, malformed frames and timeouts are refused.

Check: `swift test --filter UILensTransportTests`, and an end-to-end test that launches a real host.

## Execution plan

1. `UILensTransport`: socket, framed connection, `HostChannel`, host side, `HostLauncher`; tests over real sockets and real child processes.
2. `UILensRuntime`: a registry made from a received index, with proxy stories.
3. `UILensPreview`: the host scene for macOS and iOS; `DesignSystemPreview` and `uilens.json` in the sample.
4. `UILensApp`: projects, one session per project, rebuild on change, relaunch with state kept, still image and the interactive window.
5. `scripts/e2e-host.sh`, a window snapshot of the desktop driving the sample, the simulator when it is free, `docs/architecture.md`.
