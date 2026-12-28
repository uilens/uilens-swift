# Connect a project

`uilens init` adds a development-only preview host to a Swift package or an Xcode project. Your targets are not edited and never depend on UILens. The desktop does the same steps in a window.

```bash
uilens init
```

```bash
uilens build
```

```bash
uilens open
```

Each command takes the project's directory as an argument; without one it uses the current directory.

## What `init` does

1. **Detects** the project by asking SwiftPM (`swift package describe`) or Xcode (`xcodebuild -list`, `-showBuildSettings`). It prints targets, products, platforms and the toolchain.
2. **Shows** every file as a diff that `git apply` accepts.
3. **Asks**, then writes everything or nothing. `--yes` skips the question, `--dry-run` stops before it.

UILens finds no views by itself. It adds one sample story and one test; you write the others and list them in `PreviewStories.swift`.

| Option | |
| --- | --- |
| `--target <name>` | The library product or framework to preview; repeat for several. Needed when there is more than one |
| `--platform macOS\|iOS` | Default: macOS when every chosen target supports it, else iOS |
| `--name <text>` | The name the desktop shows |
| `--container <file>` | The `.xcodeproj` or `.xcworkspace`, when there are several or a package beside it |
| `--resolve` | Allows downloading packages: `xcodebuild` needs them before it can describe a project that uses remote ones, directly or through a local package |

Running it again changes nothing except a missing `.gitignore` line and an outdated copy of the SDK. An existing file is never overwritten: `init` names it and stops.

### What it adds

| Path | Commit it? | |
| --- | --- | --- |
| `uilens.json` | Yes | Which host to build and what to watch |
| `UILensPreview/` | Yes | The preview host, its stories and their tests: a Swift package, or an Xcode project of its own |
| `.gitignore` | Yes | Two lines |
| `.uilens/` | No, ignored | The copy of the UILens SDK and a record of the generated files |

A Swift package previewed on macOS gets a package in `UILensPreview/` that depends on yours by path. iOS and Xcode frameworks get a separate Xcode project there, because SwiftPM alone builds no iOS application.

### Limits with Xcode

- **Views in an app target cannot be previewed.** Another program can import a framework or a package, not an app. Move the views to a framework or a local package, make them `public`, and link the app with it. UILens says so and does not edit your project file.
- The preview project refers to your `.xcodeproj` and builds the framework from it. It has the configurations Debug and Release; a framework with other names only needs those two added.
- An iOS host needs a simulator: `uilens build --simulator <udid>`.
- Xcode itself creates an empty `.swiftpm` directory in every local package it builds. Git does not show it.
- A target that covers the whole package directory (`path: "."`) would compile `UILensPreview/` too. `init` stops and says what to change.

## Building

`uilens build` builds only the preview host and what it links. It prints the exact command, the progress and, on failure, each error with its file and line. Ctrl-C stops the compiler. `--release` builds the optimized host used for profiling; `--jobs <n>` limits parallel work.

**Nothing is downloaded without your word.** When packages are missing, the build names them and stops. Allow it once with:

```bash
uilens build --resolve
```

Building runs your project's manifests, macros and build plugins, as Xcode does. Do not build a project you do not trust.

### What is reused

The build system is not started at all when these are unchanged since the last success and the built host is still in its place: host target and platform, configuration, toolchain, UILens SDK, protocol version, manifests and resolved versions (by content), and the watched sources, the preview directory, packages used by path and Xcode projects outside the root that the host refers to (by size and modification time, symbolic links followed). Otherwise the build is incremental, and the first line says what changed.

`uilens build --clean` starts from nothing. `uilens doctor` shows the toolchain, the SDK, the host, missing downloads and the last build, and changes nothing.

### Where the output goes

`~/Library/Caches/UILens/Projects/<id>/`, never your project's `.build`. When `UILENS_STATE_DIR` is set, `$UILENS_STATE_DIR/builds/<id>/`. Safe to delete at any time:

```bash
rm -rf ~/Library/Caches/UILens
```

## Tests

`uilens test` runs the tests in `UILensPreview/` when it is given neither `--package` nor `--project`.

They are built next to the host's build output, not in your project, and separately from the host, so the first run compiles everything once more. Missing packages, and other versions than the ones downloaded before, stop it as they stop a build; allow the download with `uilens test --resolve`. In the desktop, **Find Tests** asks in the same way.

## Undo

```bash
uilens init --remove
```

Save wanted captures and artifacts before removal. The command previews the generated file changes and removes unchanged generated files, its ignore entries, SDK copy, captures, artifacts, creation record and project build cache. It lists and keeps changed or added preview files such as stories and a `Package.resolved`.

A clone may lack the ignored creation record. In that case follow the [manual rollback guidance](integration.md#recover-or-disconnect) and preserve any files the integration did not create.
