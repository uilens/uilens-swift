---
status: in progress
priority: P0
complexity: 4
readiness: 100%
agent: Claude Code / claude-opus-5-6
---

# T9.3. Packaging and the alpha pipeline

`UILens.app` for Apple silicon with the CLI and the SDK, a ZIP with checksums, install and uninstall instructions, release notes and a CUE-generated workflow that builds the candidate and publishes nothing by itself.

Done when a candidate built from a clean checkout runs outside it, passes the end-to-end script and leaves nothing behind after removal. Signing and notarization are documented as they are.

Check: `scripts/package-app.sh` and `scripts/e2e-desktop.sh` from a clean checkout.

## Execution plan

1. SDK: `packaging/sdk`, `scripts/make-sdk.sh`, `scripts/check-sdk.sh` (build with the network blocked).
2. Application: `packaging`, `scripts/package-app.sh`; two runs give the same bytes, no path of this Mac in the files.
3. Samples without UILens: `Samples/CleanPackage`, `Samples/XcodeApp`; `scripts/check-release-isolation.sh` takes any package.
4. `scripts/e2e-desktop.sh` against the ZIP. Stages that need T9.1, T9.2 and T10.2 report NOT RUN until those land; then run it with `--require-all`.
5. CI: `ci/workflow.cue`, `ci/alpha.cue`; nothing publishes.
6. `docs/install.md`, `docs/release.md`, `docs/releases/0.1.0-alpha.1.md`.
