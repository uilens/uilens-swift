# T9.2. Done

Merged with [PR 6](https://github.com/uilens/uilens-swift/pull/6) and [PR 8](https://github.com/uilens/uilens-swift/pull/8).

## What was done

- `uilens init`, `open`, `build`, `test`, `doctor`, and the same steps in a window. A diff is shown before anything is written; nothing is overwritten; a second run changes nothing; undo is in [onboarding.md](../../docs/onboarding.md).
- Only the preview target and what it depends on is built, outside the project. The cache key covers target, configuration, platform, toolchain, sources, dependencies, SDK and protocol.
- Packages are downloaded only when asked for.

## How it was checked

- `swift test --filter UILensProjectTests` on temporary projects.
- Copies of `Samples/CleanPackage` and `Samples/XcodeApp` with the packaged command; the objects an edit compiles are listed in [t9-desktop.md](../../docs/evidence/t9-desktop.md).

## Not covered

- Views in an application target cannot be previewed; they have to be in a framework or a package.
- Physical devices.
