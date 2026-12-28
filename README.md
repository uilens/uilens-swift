# UILens Swift

A native story catalog for SwiftUI, AppKit and UIKit components and full screens that already exist in your Swift projects. It mirrors [UILens KMP](https://github.com/uilens/uilens-kmp) module by module and writes the same `index.json` (schema 1).

It is a viewer, not an editor. There are two kinds of edit, and the catalog labels them differently:

- **Mode A, live properties:** a control changes the running preview. Nothing is rebuilt and no source file is touched.
- **Mode B, source edits:** UILens rebuilds and relaunches the preview host, then returns to the same story and state.

**Status:** the first alpha, 0.1.0-alpha.1, is a candidate and is not published. [docs/parity.md](docs/parity.md) lists what is done and how it was checked, [plan/](plan/README.md) what is left.

There are two ways to use it:

- **UILens Desktop**, a prebuilt application. It connects to your project, builds only a small preview host with the components you choose, and stays open while that host is rebuilt.
- **A catalog of your own**, an application you compile from this package.

![AppKit button story](docs/evidence/t1-appkit-button.png)

## UILens Desktop

[Install a ready application](docs/install.md) once per Mac and follow the [integration runbook](docs/integration.md) for each project. The bundled CLI connects a separate preview host to the offline SwiftPM SDK. A [versioned source package](docs/integration.md#pin-a-source-release) is an option for teams maintaining their own preview manifest.

Until a release is available, build one local candidate from this repository:

```bash
scripts/package-app.sh
```

For the commands below, run `export PATH="$PWD/.build/package/UILens.app/Contents/Helpers:$PATH"` before changing directories. Open `.build/package/UILens.app`, choose **New Project…** and pick the folder of a Swift package or an Xcode project. UILens shows every file it would write before it writes any. The same from a terminal, in your project:

```bash
uilens init
```

```bash
uilens open
```

```bash
uilens test
```

```bash
uilens profile --story example--default --warmup 3 --repeat 20 --output report.json
```

`uilens` is `UILens.app/Contents/Helpers/uilens`. No view is found by itself: `init` adds one sample story, and you write the others in `UILensPreview/`. To try it without a project of your own, copy `Samples/CleanPackage` or `Samples/XcodeApp`.

- [Install, use and remove](docs/install.md)
- [Connect a project](docs/onboarding.md): what is written, what is built and reused, how to undo it
- [Profiling](docs/profiling.md): what each metric means and how far to trust it
- [Architecture](docs/architecture.md): processes, protocol, `uilens.json`

## Quick start with a catalog of your own (macOS)

You need Xcode with Swift 6 or newer. See [toolchain.md](toolchain.md) for the versions checked.

```bash
cd Samples/DesignSystem/Stories
swift run DesignSystemCatalog
```

The catalog opens with the sample design system. The sample covers:

- SwiftUI components;
- an AppKit `NSControl`;
- an AppKit `NSViewController`;
- a view loaded from a XIB;
- a full screen in each of its states.

Select a story, then use the panel on the right to change its args. Callbacks appear under Actions. Use the toolbar to change the background, grid, position, zoom (Fit, 1:1 px), appearance, locale, right-to-left layout and Dynamic Type.

Launch options:

| Option | Effect |
| --- | --- |
| `--state-dir <dir>` (or `UILENS_STATE_DIR`) | Where `manager.json` (the saved state) is kept. |
| `--select <story-id>` | Opens this story. |
| `--write-index <dir>` | Writes `index.json` and `apple-index.json`, then exits. |
| `--snapshot <file.png>` | Saves a PNG of the window once it settles, then exits. |

## Reload after code changes (Mode B)

`uilens watch` rebuilds the catalog when a watched file is saved and relaunches it. The relaunched
catalog comes back to the same story with the controls you changed, as long as their names and
types still match. If a build fails, the running catalog keeps the last good preview. It shows the
errors with file:line in a banner until a build succeeds again.

```bash
swift run uilens watch --package Samples/DesignSystem/Stories --product DesignSystemCatalog --root Samples/DesignSystem/Kit/Sources --root Samples/DesignSystem/Stories/Sources
```

For the iOS catalog on a booted simulator:

```bash
swift run uilens watch --project Samples/DesignSystem/iOS/DesignSystemCatalogiOS.xcodeproj --scheme DesignSystemCatalogiOS --simulator <udid> --bundle-id dev.uilens.sample.catalog --title "Design System" --root Samples/DesignSystem/iOS --root Samples/DesignSystem/Kit/Sources --root Samples/DesignSystem/Stories/Sources
```

- Only `--root` directories are watched, for `.swift`, `.xib`, `.storyboard`, `*.xcassets` and `*tokens.json` files. Build output, `.git` and editor scratch files are ignored.
- Saves are debounced (`--debounce`, 300 ms by default). Changes made during a build are folded into one more build.
- The status line shows the outcome. **Auto** pauses and resumes watching, and **Reload** rebuilds now.
- The watcher and the catalog share the state directory (`--state-dir`, `.uilens` by default; on iOS, the app container). It holds `manager.json`, `status.json`, `control.json` and `timings.jsonl` (first build, each build, and from a change to the preview).
- New code reaches the catalog only by relaunching it. Nothing is injected into a running process.

## iPhone and iPad

The iOS catalog lives in `Samples/DesignSystem/iOS`: the UIKit framework `DesignSystemUIKit`
(a code-built view and controller, a XIB view and a storyboard scene, no UILens dependency) and
the development app `DesignSystemCatalogiOS`, whose body is `MobileCatalogScene` from
`UILensMobile`. The split view collapses into a navigation stack on iPhone, where Controls open
as a half-height sheet so the story stays visible above them.

```bash
mise exec -- xcodegen generate --spec Samples/DesignSystem/iOS/project.yml
```

```bash
xcodebuild -project Samples/DesignSystem/iOS/DesignSystemCatalogiOS.xcodeproj -scheme DesignSystemCatalogiOS -destination 'platform=iOS Simulator,name=iPhone Duo' test
```

Launch arguments are the same as on macOS (`--select`, `--state-dir`), passed through
`xcrun simctl launch <device> dev.uilens.sample.catalog --select <story-id>`.

## Add UILens to your project by hand

`uilens init` does this for UILens Desktop. For a catalog of your own:

1. Keep your components in their own module. That module must not depend on UILens.
2. Create a development-only package or target for stories. It depends on `UILensRuntime`, on `UILensDesktop` for the macOS app, and on your component module.
3. Declare stories:

   ```swift
   import UILensRuntime
   import MyComponents

   enum ButtonStories: UILensStoriesType {
       static let title = "My Kit/Button"          // story IDs derive from title + name
       static let tags = ["component"]
       static var stories: [Story] {
           Story("Default") { s in
               let title = s.arg("title", "Continue")
               let enabled = s.arg("enabled", true)
               let tap = s.action("onTap")
               return swiftUI { MyButton(title.value, action: tap).disabled(!enabled.value) }
           }
           #if os(macOS)
           Story("AppKit") { s in
               let title = s.arg("title", "Continue")
               return AppKitViewContent<MyNSButton>(make: { MyNSButton() }, update: { $0.title = title.value })
           }
           #endif
       }
   }
   ```

4. Make a catalog app:

   ```swift
   @main struct Catalog: App {
       var body: some Scene { CatalogScene("My Catalog", stories: [ButtonStories.self]) }
   }
   ```

The story body only declares args and captures closures. A view or controller is created only when the catalog mounts the story, so the registry can read every declaration without rendering. Native stories get their args in `update`, through the component's own setters. Nib-based views come from `AppKitViewContent(nib:bundle:)` and storyboard scenes from `AppKitControllerContent(storyboard:identifier:bundle:)`, which use the native loaders only.

To remove UILens, delete the stories target. Your component module never imported it. `scripts/check-release-isolation.sh` checks this for the sample.

## Tests

```bash
swift test
```

```bash
swift run uilens test --package Samples/DesignSystem/Stories
```

```bash
scripts/ios-test.sh
```

```bash
scripts/check-release-isolation.sh
```

```bash
scripts/e2e-reload.sh
```

```bash
scripts/e2e-host.sh
```

```bash
scripts/package-app.sh && scripts/e2e-desktop.sh --require-all
```

- `uilens test` runs tests once through the probe and prints each result; the exit status is 1 when a test failed. `--only <id>` runs one test or group, `--story <id>` the tests that name a story, `--list` prints what was found.
- `scripts/ios-test.sh` does the same for the iOS catalog on the first available iPhone simulator (or the UDID given).
- `e2e-reload.sh` runs Mode B on a temporary copy of the repository. It checks four things: an edit shows up at the same story, a syntax error is reported with file:line while the catalog keeps running, the fix recovers, and the timings are recorded.
- `e2e-host.sh` drives a real preview host over the socket. `e2e-desktop.sh` takes the packaged application through installing, connecting, editing, failures, profiling, tests and removal.
- `scripts/measure-desktop.py` times the packaged application; [measurements](docs/evidence/t9-desktop.md).

### Tests panel

`uilens watch` also serves the catalog's **Tests** tab. It finds the tests (`swift test list`, or `xcodebuild -enumerate-tests`) and runs what the panel asks for:

- **Run story** runs the tests that name the selected story, **Run all** runs everything, and a double tap on a row runs that test or group. **Re-run** in the details runs only the selected test. **Cancel** stops the run.
- Each test shows not run, queued, running, passed, failed, skipped or cancelled, with its duration. A result from before the last rebuild is marked **stale**.
- A failed snapshot shows **Expected**, **Actual** and **Diff** next to the message; the preview is left alone.
- On iOS the tests run on a companion simulator of the same model and OS (`<name> (UILens tests)`, made on first use), because `xcodebuild test` would close the catalog. `--test-simulator <udid>` picks another.
- The panel and the watcher share files in `<state dir>/tests`: `catalog.json`, `request.json`, `run.jsonl` and `run.log`. The log is per run, not per test.

### Snapshot tests

Name the stories a test covers with `.stories(...)` and verify a story against its golden:

```swift
import Testing
import UILensTesting

@MainActor @Suite struct SnapshotTests {
    let snapshots = StorySnapshots(registry: StoryRegistry(MyStories.all), goldens: goldensURL)

    @Test(.stories("design-system/card--default"))
    func card() throws { try snapshots.verify("design-system/card--default", appearance: .dark) }
}
```

- Goldens are kept per platform, OS major version, idiom, appearance, scale, viewport and renderer: `macos-27/mac/dark@2x/fit/design-system.card--default.swiftui.png`. The sample's are in `Samples/DesignSystem/Goldens`.
- With no golden for the current platform the test is skipped, never failed: a difference between platforms is not a regression.
- Only `--record` (`UILENS_RECORD=1`) writes goldens: `swift run uilens test --package Samples/DesignSystem/Stories --record --only <id>`.
- macOS compares in the test process with pixel-diff. On iOS the test only captures the image; the probe compares it on the Mac.
- Failed comparisons write `expected.png`, `actual.png` and `diff.png` to `.uilens/artifacts` (`--artifacts`).

### CI

`.github/workflows/*.yml` are generated from `ci/*.cue` by `scripts/gen-ci.sh`; edit the CUE files and commit both. Jobs run on free `macos-latest` runners with the tools `mise.toml` pins. The `generated` job fails when the YAML is out of date.

## Limitations

- Only properties a story declares as args can be edited.
- `other` types are listed but cannot be edited.
- A property that only takes effect at init needs **New instance** in the toolbar, and that instance's state is lost.
- Render time is measured to the next run-loop turn after the change is committed. This is close to the next frame, not a GPU timestamp.
- AppKit XIB and storyboard stories in a SwiftPM package need a build that compiles them: Swift Build (the default from Swift 6.4, or `swift build --build-system swiftbuild`) or Xcode. SwiftPM's older native build system copies them uncompiled; the story then says so instead of crashing, and the sample's tests that need them report skipped.
- Snapshot goldens exist for macOS 27 and iOS 27 (iPhone Duo) only; other OS versions report the snapshot tests as skipped until goldens are recorded there.
- On iPhone the canvas pans only through its position setting: a plain drag would take touches from the story's own controls.
- iPadOS is checked on the unfolded iPhone Duo (regular width). The installed iOS 27.1 runtime offers no iPad device.

## Layout

| Path | What |
| --- | --- |
| `Sources/UILensCore` | Model and index schema, no UI imports (KMP `uilens-core`) |
| `Sources/UILensRuntime` | Story DSL, args state, registry, SwiftUI, AppKit and UIKit hosts (KMP `uilens-runtime`) |
| `Sources/UILensManager` | Catalog UI (KMP `uilens-manager`) |
| `Sources/UILensManager/HostSupport.swift` | Launch options, state file, reload monitor, index writer shared by both shells |
| `Sources/UILensDesktop` | macOS app shell (KMP `uilens-desktop`) |
| `Sources/UILensMobile` | iPhone and iPad app shell |
| `Sources/UILensWatch` | Mode B: file filter, debounce, rebuild queue, builders, hosts, FSEvents |
| `Sources/UILensApp` | UILens Desktop, the prebuilt application |
| `Sources/UILensProtocol`, `Sources/UILensTransport` | Messages between the desktop and a preview host, and the Unix socket |
| `Sources/UILensPreview` | The preview host a project links into its development-only target |
| `Sources/UILensProject` | `uilens.json`, detection, onboarding, host builds and their cache |
| `Sources/UILensProfiler`, `Sources/UILensProfile` | Measuring inside the host; statistics, comparison, budgets and export |
| `Sources/UILensCLI` | The `uilens` command: `init`, `open`, `build`, `test`, `profile`, `doctor`, `watch` |
| `Sources/UILensTesting` | `StorySnapshots` and `.stories(...)` for test targets |
| `Sources/UILensGoldens` | Golden comparison with pixel-diff (macOS) |
| `Sources/UILensTestProbe` | Finds and runs tests (`swift test`, `xcodebuild`), serves the Tests panel |
| `Sources/UILensManager/Tests*.swift` | The Tests panel and its model |
| `ci` | Source of `.github/workflows/*.yml` |
| `packaging`, `scripts/package-app.sh` | `UILens.app` and the SDK it carries ([release](docs/release.md)) |
| `Samples/CleanPackage`, `Samples/XcodeApp` | Ordinary projects without UILens, to try connecting one |
| `Samples/DesignSystem/Kit` | Existing components that do not depend on UILens |
| `Samples/DesignSystem/Stories` | Their stories and the `DesignSystemCatalog` app |
| `Samples/DesignSystem/iOS` | UIKit framework, its stories, the iOS catalog app and its tests (xcodegen) |

- [Implementation brief](AGENT-PROMPT.md)
- [Milestones](plan/README.md)
- [Parity with KMP](docs/parity.md)

## License

Apache License 2.0 — see [LICENSE](LICENSE).
