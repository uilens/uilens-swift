---
status: in progress
priority: P0
complexity: 3
readiness: 100%
agent: Claude Code / claude-opus-5-5
---

# T1. Story contract and macOS vertical slice

Define the typed registry and build a launchable macOS sample with one existing SwiftUI view and one AppKit view/controller.

## Done when

A clean checkout renders both from a demo module in the same catalog; tests verify stable IDs and typed args.

## Execution plan

1. Record the UILens KMP reference SHAs and write the parity matrix in `docs/parity.md`.
2. Root SwiftPM package: `UILensCore` (no UI imports; KMP schema 1 types, Apple extensions, arg values and validation), `UILensRuntime` (DSL, `@Observable` args state, registry, action log, telemetry, SwiftUI and AppKit hosts), `UILensManager` (minimal catalog: tree, search, canvas, controls, actions, status line), `UILensDesktop` (macOS app shell). Tests in `Tests/UILensCoreTests` and `Tests/UILensRuntimeTests`, including a round trip of the KMP `sample-index.json`.
3. `Samples/DesignSystem/Kit`: a stand-alone package of existing components that does not depend on UILens (SwiftUI button and card, AppKit `NSView` badge and `NSViewController` form).
4. `Samples/DesignSystem/Stories`: a development-only package with the explicit registry and the `DesignSystemCatalog` macOS executable.
5. Verify with `swift test` at the root and in the stories package. Then `swift run DesignSystemCatalog` must show both engines in one catalog with a property change (screenshot), and `git status` must show the kit's sources unchanged. Record the toolchain and minimum OS in `toolchain.md`.
