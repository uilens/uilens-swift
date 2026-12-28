---
status: in progress
priority: P1
complexity: 3
readiness: 100%
agent: Codex / GPT-6
---

# T11. Desktop distribution and SDK integration

A developer or agent can connect a supported library to one installed Desktop and keep the shipping product isolated. Document the versioned SwiftPM and offline paths and demonstrate them on a separate consumer.

## Execution plan

1. Audit packaging, SDK manifests, CLI onboarding and release guards.
2. Exercise a disposable consumer with the bundled helper, compare release builds and check the SDK offline. Cover any integration defect with a regression test.
3. Link the installation, integration and release instructions from README.md and AGENTS.md. Record results and remaining interactive checks.
