# Parity with UILens KMP

Reference: `uilens/uilens-kmp` `main` at `815a90770d009cffb19a92694d47c2844774f88d` (GitHub, read 2026-12-13) and the local clone `../kstage` at `bcb93db` ("T3.1: close the task"), which adds `Tests.kt` and `Viewport.kt` to the GitHub state. Evidence for KMP rows is the path in that tree; evidence for Swift rows is the path here.

Legend: **KMP done** = implemented in KMP today; **KMP planned** = only in a KMP task; **Swift-native** = Apple-only, no KMP counterpart; **Out** = intentionally out of scope.

| Capability | KMP | Evidence (KMP) | UILens Swift | Evidence (Swift) |
| --- | --- | --- | --- | --- |
| Story model, index schema 1 | KMP done | `uilens-core/.../core/{Args,StoryId,StoryIndex,TitlePath,StoryState,Viewport}.kt` | Done (T1), same JSON | `Sources/UILensCore`, `Tests/UILensCoreTests` (round trip of KMP `sample-index.json`) |
| Test model and events | KMP done | `uilens-core/.../core/Tests.kt` | Done (T1 model, T5 probe) | `Sources/UILensCore/Tests.swift`, `Sources/UILensTestProbe`, `Tests/UILensTestProbeTests` |
| Story DSL, args, actions | KMP done | `uilens-runtime/.../{Meta,StoryScope,ArgsState}.kt` | Done (T1) | `Sources/UILensRuntime/{Story,ArgsState}.swift` |
| Arg rejection with reason | KMP done | `ArgsState.kt` (`ArgRejectedException`) | Done (T1) | `ArgSpec.validate`, `ManagerState.set` |
| Changed declaration restarts arg | KMP done | `ArgsState.declare` | Done (T1) | `ArgsState.declare`, test `aChangedDeclarationRestartsFromItsDefault` |
| Action log | KMP done | `ActionLog.kt` | Done, bounded (T1) | `ActionLog` |
| Render telemetry, 100 ms budget | KMP done | `RenderTelemetry.kt`, `Status.kt` | Done (T1); frame end approximated by the next run-loop turn | `RenderTelemetry`, `StatusLineView` |
| Registry generation | KMP done (KSP) | `uilens-ksp/` | Explicit registry done (T1); macros in T7 | `StoryRegistry` |
| Build plugin tasks | KMP done (Gradle) | `uilens-gradle-plugin/` | `--write-index` done (T1); plugin commands in T7 | `IndexWriter` |
| Desktop window, state file | KMP done | `uilens-desktop/.../{Main,FileStore}.kt` | Done (T1) | `Sources/UILensDesktop` |
| Tree, search, tag chips, fold, counts | KMP done | `Sidebar.kt`, `TreeRow.kt`, `Catalog.kt` | Done (T1) plus platform filter | `Sources/UILensManager/Sidebar.swift` |
| Canvas backgrounds, grid, position, zoom | KMP done | `Canvas.kt`, `CanvasToolbar.kt` | Done (T1) | `Canvas.swift` |
| Pan | — (KMP has none) | — | Done: option-drag and pinch | `CanvasView` |
| Pixels (1:1 physical) | KMP done for viewports | `Canvas.kt` `ZoomMode.Pixels` | Scale rule done and tested; raster validation in T2 | `CanvasView.scale` |
| Controls panel, reset, reset all | KMP done | `Controls.kt`, `Choices.kt`, `RangeControl.kt`, `ColorControl.kt`, `Field.kt` | Done (T1) | `Controls.swift` |
| Undo/redo of controls, named variants, snippet | — | — | Done (T1) | `ManagerState.undo/redo`, `VariantsBar`, `Snippet` |
| Environment: theme, locale, RTL, font scale | KMP planned (T2) | `plan/T2` | Appearance, locale, RTL, Dynamic Type, Reduce Motion done (T1) | `StoryEnvironment`, `EnvironmentMenu` |
| Device frames, OS chrome | KMP planned (T2) | `plan/T2` | Not started (T2/T3) | — |
| Hot reload | KMP done (Compose Hot Reload) | `HotReload.kt` | Done (T4) as rebuild + relaunch only (creator's decision), macOS and simulator | `Sources/UILensWatch`, `Sources/UILensCLI`, `scripts/e2e-reload.sh` |
| Tests panel, goldens, diff | KMP planned (T3); Tests panel files exist locally | `plan/T3`, `TestsPanel.kt` | Done (T5): grouped tree, run story/all/selected, cancel, stale, expected/actual/diff, macOS and iOS | `Sources/UILensManager/Tests{Panel,Model}.swift`, `Sources/UILensTesting`, `Sources/UILensGoldens`, `docs/evidence/t5-*.png` |
| Web client, remote agents | KMP planned (T4–T7) | `plan/T4`…`T7` | Out until T6 approval | — |
| Addons, MCP | KMP planned (T8) | `plan/T8` | Out until T6 approval | — |
| SwiftUI host | — | — | Done (T1) | `SwiftUIHost.swift` |
| AppKit `NSView` / `NSViewController` host | Swift-native | — | Done (T1) | `AppKitHost.swift`, sample tests |
| XIB via `NSNib` | Swift-native | — | Done (T1, sample `NoticeView.xib`) | `AppKitViewContent(nib:)` |
| Storyboard via `NSStoryboard` / `UIStoryboard` | Swift-native | — | Done (T3), macOS and iOS fixtures | `AppKitControllerContent(storyboard:)`, `docs/evidence/t3-appkit-storyboard.png`, `docs/evidence/t3-ios-storyboard-iphone.png` |
| UIKit host, iOS/iPadOS catalog | Swift-native | — | Done (T3), checked in the iOS Simulator only; a wide layout on the unfolded iPhone Duo, no iPad | `UIKitHost.swift`, `Sources/UILensMobile`, `docs/evidence/t3-ios-*.png` |
| Apple index (`apple-index.json`) | Swift-native | — | Done (T1) | `AppleIndex` |
| Prebuilt desktop beside the project's build | KMP differs: Gradle runs its desktop on the project's JVM | `uilens-desktop/build.gradle.kts` | Done (T9.1), macOS arm64 alpha candidate, not published | `Sources/UILensApp`, `scripts/e2e-desktop.sh`, `docs/evidence/t9-desktop.md` |
| Desktop–host protocol | — | — | Done (T9.1): 1.0 over a Unix socket; foreign versions, malformed catalogs and oversized messages refused | `Sources/UILens{Protocol,Transport}`, `scripts/faulty-host.py` |
| Connecting a project | KMP done (Gradle plugin) | `uilens-gradle-plugin/` | Done (T9.2): `uilens init`, `open`, `build`, `test`, `doctor` and the same in a window, SwiftPM and Xcode | `Sources/UILensProject`, `docs/onboarding.md` |
| Interactive preview in the canvas | KMP done (same process) | `Canvas.kt` | Not possible with public API across processes: a window of the host over a labelled still | `docs/architecture.md` |
| Profiling of a story | — | — | Done (T10): macOS and iOS Simulator; no GPU times, no device | `Sources/UILens{Profiler,Profile}`, `docs/evidence/t10-profiler-overhead.md` |
| Android XML | — | — | Out | — |
