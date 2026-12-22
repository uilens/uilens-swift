---
status: in progress
priority: P0
complexity: 5
readiness: 0%
agent: Claude Code / claude-opus-5-6
---

# T9.1. Desktop and preview host

The desktop application, the host scene and the connection between them.

Done when stories of a separately built host show in the desktop; args, environment, actions and stills work live; the desktop survives a host crash, a failed build and a relaunch with the story and its state kept; several projects stay apart; wrong tokens, foreign versions, malformed frames and timeouts are refused.

Check: `swift test --filter UILensTransportTests`, and an end-to-end test that launches a real host.
