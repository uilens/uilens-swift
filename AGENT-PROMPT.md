# Implementation brief: UILens Swift

This brief merges two earlier briefs and resolves their conflicts. Where they disagreed, the
**Resolutions** table below wins. The original native brief is kept in
[docs/briefs/native-brief.md](docs/briefs/native-brief.md) for reference; the second brief
("mirror UILens KMP module by module") was supplied by the creator in chat and its content is
merged here.

## Goal

UILens Swift is a native, Storybook-style **viewer and testbed** for SwiftUI, AppKit and UIKit
components and full screens that already exist in Swift projects, on macOS, iOS and iPadOS. It
mirrors [UILens KMP](https://github.com/uilens/uilens-kmp) (formerly KStage) module by module
and keeps its model, index JSON and behavior where the runtimes allow it. It never authors UI
and never writes the host's source code.

## Sources (read-only)

- UILens KMP: local clone `../kstage` (GitHub `uilens/uilens-kmp`). Reference SHAs are recorded
  in [docs/parity.md](docs/parity.md). Read `AGENTS.md`, `README.md`, `design/*`, `research*`,
  `uilens-core`, `uilens-runtime`, `uilens-manager`, `uilens-desktop`, `uilens-junit`,
  `samples/design-system`. Never change it.
- Figma: <https://www.figma.com/design/6kv8BFiELyQpeqB5UZDx2S/UILens> (catalog window, canvas at
  100%, Controls, Tests running, screenshot diff).
- Apple docs: SwiftUI hosting, [AppKit integration](https://developer.apple.com/documentation/swiftui/appkit-integration),
  [UIKit integration](https://developer.apple.com/documentation/swiftui/uikit-integration),
  [AppKit resource management](https://developer.apple.com/documentation/appkit/resource-management),
  [UIKit resource management](https://developer.apple.com/documentation/uikit/resource-management).

## Resolutions

| Topic | Native brief | KMP-mirror brief | Resolution |
| --- | --- | --- | --- |
| Repository | `uilens/uilens-swift`, this folder | `pyrlyn/ui-lens-swift` (`../ui-lens-swift`) | This folder (`uilens/uilens-swift`). `../ui-lens-swift` is not touched. |
| Target names | StoryCore, adapters, TestBridge, CLI | One Swift target per KMP module | KMP names (table below). StoryCore = `UILensCore`, TestBridge = `UILensTestProbe`. Adapters live in `UILensRuntime` behind `#if os(...)`. |
| Story ID | Independent of the display title | `StoryId.of(title, name)` | KMP rule: `slug(title segments)/…--slug(name)`. The title path is the stable catalog path; a display-only `label` may differ, so renaming the label never changes the ID. |
| Index JSON | Versioned, validated | Same field names, `schemaVersion = 1` | `index.json` is byte-compatible with KMP schema 1 (KMP rejects unknown keys, so no extra keys there). Apple-only facts (engine, source kind, platforms, defaults, label) go in a sibling `apple-index.json` keyed by story ID. |
| Registration | Explicit deterministic registry; discovery later if justified | Macros `@UILensStories` generate the registry | Both: the explicit registry is the base; the `@UILensStories` macro (swift-syntax, approved) only generates the same registry code for declarations the author marks. No runtime symbol scanning. |
| XIB/storyboard discovery | Native loaders only; no generic XML interpreter | Scan `.xib`/`.storyboard` for top-level objects, classes, outlets, runtime attributes | A build-time metadata scan (Foundation `XMLParser`) of allowlisted roots lists objects, classes, identifiers, outlets and `userDefinedRuntimeAttributes` into the index. Views are only ever created by `NSNib`/`NSStoryboard`/`UINib`/`UIStoryboard` from compiled, bundled resources. |
| Mode B reload | Rebuild, restart the host; no injection or linker tricks | Prefer loading the rebuilt dylib | **Restart only** (creator's decision): rebuild, then relaunch the preview host (macOS app or simulator app) and restore the snapshot. No `dlopen` of rebuilt code. The status line names the path used. |
| Screenshot diff | Do not invent a framework | Goldens per state, light and dark | [pyrlyn/pixel-diff](https://github.com/pyrlyn/pixel-diff) (approved) compares on macOS. iOS captures are compared on the Mac. Goldens are never recorded silently: recording needs an explicit flag. |
| Dependencies | Maintained deps allowed | None without permission | Approved: swift-syntax, pixel-diff. Anything else needs the creator. |
| Delivery | Small PRs when authorized | One PR on a feature branch, never push `main`, never merge | Feature branches and PRs only, opened when the creator authorizes pushing. Never push to `main`, never merge. |
| Scope beyond KMP | Parity matrix, opt-in extensions | Expanded catalog coverage (§7.1) and CI in CUE | Both are tasks: coverage is T8, CI is part of T5. |

## Product rules

1. Viewer, not editor: preview edits never rewrite source, Figma or production settings. A future
   source write-back would be a separate opt-in with a diff, outside this brief.
2. Two editing modes, labelled as different operations in the UI:
   - **Mode A, live properties:** no rebuild.
   - **Mode B, source edits:** watch, rebuild, relaunch, restore.
3. The catalog shows each component's design: tokens, colors, typography, spacing, light and dark,
   and states.
4. Platforms: macOS shows SwiftUI and AppKit, iOS and iPadOS show SwiftUI and UIKit. Stories can be
   written in code, XIB or storyboard. Where a component exists in more than one toolkit, the
   variants are shown side by side. No Android XML.
5. Customer production modules never depend on UILens. Stories live in a development-only target,
   and a release build proves UILens, stories and fixtures are absent.
6. A broken story, nib or extension is reported and skipped and is never fatal to the catalog.
   A story that throws or fails to load shows a failure view while the rest of the UI keeps working.

## Modules (Swift counterpart of each KMP module)

| KMP module | Swift target | Responsibility |
| --- | --- | --- |
| `uilens-annotations` | `UILensAnnotations` | Macro declarations `@UILensStories`, `@UILensIgnore`, `@StoryTest`; marker protocol `UILensStoriesType`. |
| `uilens-core` | `UILensCore` | No UI imports. `ArgType`, `Control`, `ArgSpec`, `StoryId`, `TitlePath`, `StoryState`, `StoryEntry`, `StoryIndex` (schema 1), `Viewport`, test model (`TestId`, `TestNode`, `TestStatus`, `TestArtifact`, `TestResult`, `TestEvent`), Apple extensions (`AppleStoryInfo`), arg values and validation, `ManagerSnapshot`. |
| `uilens-runtime` | `UILensRuntime` | DSL (`StoriesMeta`, result builders, `arg`, `action`), `@Observable` `ArgsState`/`Arg` with `ArgRejected`, `StoryRegistry`, `StoryHost`, `StoryInstance`, `ActionLog`, `RenderTelemetry`, SwiftUI host, AppKit host (`NSView`, `NSViewController`, `NSNib`, `NSStoryboard`), UIKit host (`UIView`, `UIViewController`, `UINib`, `UIStoryboard`). |
| `uilens-ksp` | `UILensMacros` | swift-syntax macro implementation that generates registry conformance. |
| `uilens-gradle-plugin` | `UILensPlugin` + `uilens` CLI | Command plugins `uilens-index`, `uilens-run`, `uilens-test-setup`. The CLI also provides `watch`, `scan` (XIB/storyboard metadata), `test`. |
| `uilens-junit` | `UILensTestProbe` | Runs XCTest/Swift Testing through `swift test`/`xcodebuild test`, writes KMP `TestEvent` JSON lines. |
| `uilens-manager` | `UILensManager` | Catalog UI in SwiftUI, one view per KMP sub-screen part (`ManagerView`, `SidebarView`, `TreeRowView`, `StoryHeaderView`, `CanvasView`, `CanvasToolbarView`, `ControlsPanelView`, `ActionsPanelView`, `SideTabsView`, `TestsPanelView`, `StatusLineView`, `ManagerColors`/`ManagerType` from KMP `design/tokens.md`). |
| `uilens-desktop` | `UILensDesktop` | macOS app shell (window 1320×860), state file `.uilens/manager.json`, index writer, test adapter, screenshot rendering, goldens. |
| — | `UILensMobile` | iOS/iPadOS catalog host with native navigation (not a squeezed desktop window). |
| `samples/design-system` | `Samples/DesignSystem` | Existing-component sample (`DesignSystemKit`, no UILens dependency) and its stories, in SwiftUI, AppKit, UIKit, XIB and storyboard. |
| — | `Catalog/UILensCatalog` | UILens's own manager components as stories, run in the same host (T8). |

The deployment floor is macOS 14 / iOS 17 (Observation). Only the hosts in `toolchain.md` are
runtime-verified; older OS versions are compile-checked only.

## Mode A: live properties

- A story is a thin declaration that creates the existing view or controller and passes args into
  its public API. Args live in an `@Observable` `ArgsState`. SwiftUI stories read the args and
  re-render. UIKit and AppKit stories receive changed args in an `update` closure that calls
  setters, or KVC for `@IBInspectable` and runtime attributes on nib-based views. Only a story that
  says it needs a new instance gets one, and the catalog says so.
- Validation follows KMP: a wrong type or an out-of-range value is rejected, the old value stays,
  and the reason is shown under the control. Reset and Reset all work. Persisted overrides are
  validated against the current declaration. A changed declaration restarts that arg from its
  default, with a notice.
- Undo and redo work for preview controls. Named variants are saved locally and can be exported as a
  preset JSON or a Swift snippet.
- `RenderTelemetry` measures the time from an arg change to the next drawn frame, with a 100 ms
  budget. The status line shows the median.
- Environment comes from the story context: appearance, locale and RTL, Dynamic Type size, Reduce
  Motion, a mock clock and injected fixtures. No real accounts and no network.

## Canvas

- Backgrounds: Light, Dark, Checkerboard (C9CBD1 on FFFFFF, 11 pt tiles), Custom hex.
- Grid steps: 4, 8, 10, 16, 20, 24, 32, 40.
- Positions: Center, Left, Right, Top, Bottom.
- Zoom: 25…400 %, plus Fit and Pixels. Pan is supported.
- Zoom and pan never change the story's layout or args. Settings are kept per story, as in KMP
  `CanvasSettings`.
- **Pixels (100 %) means one rendered raster pixel per physical backing pixel**, not one point per
  pixel. A screen story with a `Viewport` is laid out once at its logical size and render scale,
  then drawn at Fit, a percentage or Pixels. Validate with a 100×100 one-pixel checkerboard at
  backing scales 1 and 2.
- The catalog says whether the chrome is simulated or a real host.

## Mode B: source edits (restart only)

- `uilens watch` watches allowlisted roots with FSEvents: `.swift`, `.xib`, `.storyboard`,
  `.xcassets` and token files. It debounces saves, coalesces atomic renames, ignores build output,
  and keeps a bounded rebuild queue.
- It runs `swift build` for packages or `xcodebuild` for app targets. On success it writes the
  snapshot, then relaunches the host: the macOS app, or `simctl install` and `launch` on the selected
  simulator.
- The snapshot extends KMP `ManagerSnapshot`: `selected`, `collapsed`, `tags`, `canvas`, plus
  `args`, `variant`, `sideTab`, `scroll`, `windowFrame` and `platformFilter`. Unknown keys are
  ignored, and an unreadable file only warns. An arg is kept only while its name and type still
  match.
- On a failed build the running host keeps the last good render. It receives diagnostics with
  file:line through `.uilens/status.json` and shows a stale banner until recovery. Manual Reload and
  watch opt-out are required. Timings are measured separately:
  - the first build;
  - a change until the preview succeeds;
  - an arg change until the first frame.

## Discovery

Code stories are registered explicitly or through `@UILensStories`. `uilens scan` reads XIB and
storyboard metadata from allowlisted roots into `apple-index.json`. An object with no story is
listed as "discovered, no story" and previewed with defaults when its class is known to the host.
Source kinds are `swiftui`, `uikit-code`, `appkit-code`, `xib` and `storyboard`.

## Tests

- `UILensTestProbe` is a thin, replaceable adapter. It does not add a new assertion framework.
  Test IDs are stable. Groups are suites and classes. Results are KMP `TestEvent`s with
  logs and artifact paths.
- The Tests panel shows these states: not run, queued, running, passed, failed, skipped,
  cancelled. It also shows duration, logs and attachments. You can run a story's tests, all tests or
  the selected tests, cancel a run, and a stale result is marked as stale.
- Selecting a failed snapshot shows the expected, actual and diff images and leaves the active
  preview alone. Re-running one test runs only that test.
- Goldens are kept separately for each platform, renderer, OS family, appearance, viewport and
  scale. Time, data, fonts and motion are pinned. A difference between platforms is never
  reported as a regression.
- CI runs on GitHub Actions. The workflow is written in CUE and the generated YAML is committed.
  Tools are installed with mise, on free macOS runners.

## Milestones

| Task | Scope |
| --- | --- |
| T1 | Contract and macOS vertical slice: parity matrix; `UILensCore` (KMP schema 1); `UILensRuntime` with the SwiftUI and AppKit hosts; a minimal `UILensManager`/`UILensDesktop`; `Samples/DesignSystem` with an existing SwiftUI view and an AppKit view and controller; tests for IDs and typed args. |
| T2 | Full manager: every sub-screen view and token, Mode A validation and undo, canvas geometry, appearance and environment, persistence, telemetry, variants, accessibility. |
| T3 | iOS/iPadOS host (`UILensMobile`, UIKit lifecycle and traits). XIB and storyboard fixtures on both OS families, loaded through native loaders. `uilens scan`. |
| T4 | Mode B: watch, rebuild, relaunch, snapshot restore, last-good preview, diagnostics, timings. |
| T5 | `UILensTestProbe`, the Tests panel, pixel-diff goldens, focused re-run, CI in CUE with mise. |
| T6 | Parity review and opt-in extensions: device runners, deep links, web viewer, remote preview. Each needs separate approval. |
| T7 | `UILensAnnotations`/`UILensMacros` (swift-syntax) and the `UILensPlugin` commands. |
| T8 | `Catalog/UILensCatalog` and expanded coverage: extra pages, states, contexts, state matrices, `docs/coverage.md`. |

## Acceptance (whole project)

A new developer can follow the README on a clean checkout and render, edit, test and reload at
least one real story on each supported engine. Every milestone records its own evidence:

- exact SHAs;
- build commands;
- target OS and runtime;
- screenshots;
- test totals;
- explicit skips;
- what remains.

No milestone is complete without its own evidence, and nothing is merged or released because an
isolated sample compiles.
