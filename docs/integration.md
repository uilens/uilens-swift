# Connect a component library to UILens Desktop

Use one [installed app and CLI](install.md) across projects. Each project builds a development host that imports its public UI and the SwiftPM SDK. Desktop talks to that process over the [host protocol](architecture.md). The shipping target has no dependency on the host, stories, fixtures or UILens. Never generate a Desktop executable per project.

## Preflight

Work in a separate checkout of a trusted project. Detection can evaluate manifests. Builds can run plugins. Record the baseline diff, pins and production Release result before making changes.

```bash
git status --short
uname -m
sw_vers -productVersion
xcodebuild -version
swift --version
command -v uilens
uilens --help
```

Use arm64 macOS 14+ with Xcode and Swift 6+. Check the app location and unset any unintended `UILENS_SDK` override. Inspect `Package.swift` or the Xcode container and choose an importable library product or framework. SwiftUI works on both platforms, AppKit on macOS and UIKit on iOS/iPadOS 17+ Simulator. The generated host uses at least the component's deployment minimum.

If the product is unclear, start with `uilens init --dry-run` to list choices. Inspect `swift package describe` for library products. With multiple containers, pass `--container` to select one. Confirm that the chosen module exports the desired types and initializers.

Stop for app-only or private views, a target that includes the preview folder, or ambiguous target ownership. Report the required extraction or visibility change to the owner. Keep production targets, signing, build phases and dependency pins intact.

## Connect

From the consumer root, substitute the actual product name. The example uses a disposable copy of [CleanPackage](../Samples/CleanPackage).

```bash
uilens init --target CleanKit --platform macOS --dry-run
uilens init --target CleanKit --platform macOS --yes
git status --short
uilens doctor
```

Review the dry run before the second command. Apply only an authorized diff limited to `uilens.json`, `UILensPreview/`, ignore rules and ignored `.uilens/` state. Use interactive `init` without `--yes` if applying by hand. If already connected, inspect the existing configuration first. Repeating init preserves it. On a fresh clone with committed preview files, `uilens build` restores the ignored SDK.

For an Xcode framework, use the container and framework name in both init commands. For example, run `uilens init --container Studio.xcodeproj --target StudioKit --platform macOS --dry-run`. For iOS use `--platform iOS` and choose an available simulator with `xcrun simctl list devices available`. See [onboarding](onboarding.md) for workspaces, multiple products and configuration constraints.

## Show real UI

Replace the sample body in `ExampleStories.swift` with a call to the existing component. For CleanKit, replace the entire `Story("Default")` declaration with

```swift
Story("Default") { s in
    let text = s.arg("text", "Coffee")
    return swiftUI {
        PriceTag(title: text.value, price: 42)
            .padding()
    }
}
```

For native components, use the appropriate make and update closures in [AppKit stories](../Samples/DesignSystem/Stories/Sources/DesignSystemStories/ComponentStories.swift) or [UIKit stories](../Samples/DesignSystem/iOS/CatalogApp/UIKitStories.swift). Use deterministic fixtures. Register additional types in `PreviewStories.all` and update the generated test's story IDs when renaming stories.

```bash
uilens build --jobs 2
uilens test
uilens build --jobs 2
```

For iOS substitute `uilens build --simulator "$UDID" --jobs 2` and `uilens test --simulator "$UDID"` with the selected UDID. For interactive acceptance run `uilens open`, select the story and change its argument. Confirm the actual component responds and Desktop stays open across a host rebuild. Record interactive steps separately if unavailable.

## Prove release isolation

Run the same production Release build before and after integration. For a macOS Swift package, point `UILENS_REPO` at a UILens source checkout for the optional artifact check.

```bash
swift build -c release --jobs 2
swift package show-dependencies
"$UILENS_REPO/scripts/check-release-isolation.sh" "$PWD"
git diff -- Package.swift Package.resolved
git status --short
```

For Xcode, build the production scheme using the project's normal Release procedure. For example, on an unsigned Simulator build use

```bash
xcodebuild -project Shop.xcodeproj -scheme Shop -configuration Release \
  -destination "platform=iOS Simulator,id=$UDID" CODE_SIGNING_ALLOWED=NO build
```

Check target dependencies, linked frameworks (`otool -L` on the product executable), symbols (`nm` on the unstripped binary) and bundled resources for UILens, your stories and fixture names. Static code can be absent from the dynamic library list. Check the graph too. `uilens build --release` optimizes the preview host and cannot prove production isolation.

Accept when the reviewed diff is confined to preview files and ignore rules, doctor reports the expected SDK, builds and tests pass, unchanged builds reuse the host, the real story works and production remains isolated. Report commands, versions, results and any unverified criteria.

## Pin a source release

The generated local dependency `.package(name: "UILensSwift", path: "../.uilens/sdk/UILensSwift")` is the default. Desktop bundles the matching SDK and vendored pixel-diff. See [SDK lookup and fallback](architecture.md#the-bundled-sdk). Customer packages may still need network access.

For a team maintaining its own **macOS SwiftPM preview** manifest, the root Git package also exports the preview and testing libraries. Only switch after the matching release tag exists. The example version is an unpublished candidate. Verify the tag and release commit first.

```bash
git ls-remote --exit-code --tags https://github.com/uilens/uilens-swift.git refs/tags/v0.1.0-alpha.1
```

Replace only the local SDK dependency in `UILensPreview/Package.swift` with

```swift
.package(url: "https://github.com/uilens/uilens-swift.git", exact: "0.1.0-alpha.1")
```

Change the package argument for both host and story dependencies to `.product(name: "UILensPreview", package: "uilens-swift")` and for the test dependency to `.product(name: "UILensTesting", package: "uilens-swift")`. Keep the consumer library dependency by path. Use just one SDK source. Substitute your preview product for `CleanKitPreview`. With permission for downloads run

```bash
swift package --package-path UILensPreview resolve
swift build --package-path UILensPreview --product CleanKitPreview --force-resolved-versions -j 2
swift test --package-path UILensPreview --force-resolved-versions -j 2
```

Review the preview lockfile, including the exact revision and pixel-diff pin. A first Git build can fetch both packages and a binary artifact. The installed app cannot refresh a Git pin. Update the preview manifest and app together. Restore the generated path dependency and its original package arguments to return to offline use.

## Recover or disconnect

- **Missing SDK or protocol mismatch** — check `command -v uilens`, `UILENS_SDK` and `uilens doctor`. Restore the complete matching app, then run `uilens build --clean`. A valid fallback copy may hide an unavailable SDK in the build log.
- **Missing packages** — inspect the requested origins and versions. Only after download approval, retry the affected command with `--resolve`. Stop on unexpected pin changes.
- **Removal** — save custom stories and wanted artifacts first. Review `uilens init --remove --dry-run`, then use `uilens init --remove` or append `--yes` for an authorized noninteractive rollback. Inspect retained files and repeat the production checks. If the ignored creation record is absent, undo only the reviewed integration diff using version control. Preserve other edits.
