# UILens Swift

https://github.com/uilens/uilens-swift

A native Apple-platform explorer and testbed for existing components and screens.

Use the [implementation brief](../AGENT-PROMPT.md) as the detailed specification; it merges two earlier briefs and lists how their conflicts were resolved. T1 is first; verify each milestone on its target host and document what was not run.

- [T1. Story contract and macOS vertical slice](T1/task.md)
- [T2. Native catalog and live property controls](T2/task.md)
- [T3. SwiftUI and UIKit host, AppKit and Interface Builder](T3/task.md)
- [T4. Source-backed preview reload](T4/task.md)
- [T5. Grouped tests, screenshot diffs and CI](T5/task.md)
- [T6. Parity review and opt-in extensions](T6/task.md)
- [T7. Story macros and SwiftPM plugin commands](T7/task.md)
- [T8. Self catalog and expanded coverage](T8/task.md)
- [T9. Prebuilt desktop, project onboarding and an alpha build](T9/task.md)
- [T10. Profiling of stories](T10/task.md)
- [T11. Desktop distribution and SDK integration](T11/task.md)

## Decisions

- Mode B reloads by rebuilding and relaunching the preview host only; no dynamic library loading (creator's decision).
- Approved dependencies: swift-syntax (macros), pyrlyn/pixel-diff (screenshot comparison).
- Work happens in this repository; `../ui-lens-swift` is not used.
- Desktop and preview host are separate processes joined by a Unix domain socket; the reasons and the contract are in [docs/architecture.md](../docs/architecture.md).
- T9 and T10 start from `acc7936`. Measured there on an Apple silicon Mac (Xcode 27.3, Swift 6.4.4): `swift test`, the sample stories (14 passed), release isolation and the Mode B end-to-end script all pass; that script's component change to preview took 14.7 s, its first build 20.7 s.
- Parity with UILens KMP is tracked in [docs/parity.md](../docs/parity.md).
