---
status: in progress
priority: P0
complexity: 4
readiness: 0%
agent: Claude Code / claude-opus-5-6
---

# T9.3. Packaging and the alpha pipeline

`UILens.app` for Apple silicon with the CLI and the SDK, a ZIP with checksums, install and uninstall instructions, release notes and a CUE-generated workflow that builds the candidate and publishes nothing by itself.

Done when a candidate built from a clean checkout runs outside it, passes the end-to-end script and leaves nothing behind after removal. Signing and notarization are documented as they are.

Check: `scripts/package-app.sh` and `scripts/e2e-desktop.sh` from a clean checkout.
