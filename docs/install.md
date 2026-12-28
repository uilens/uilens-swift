# Install, use and remove UILens Desktop

The alpha is a ZIP with `UILens.app`: the desktop, the `uilens` command and the SDK your preview target compiles against.

## Requirements

| | |
| --- | --- |
| Mac | Apple silicon. Intel Macs are not supported |
| macOS | 14 or newer. Only macOS 27 has been run; older versions are compile-checked |
| To build your components | Xcode with Swift 6 or newer, opened once so that its components are installed |
| Your project | A Swift package or an Xcode project with components for macOS 14, or iOS 17, or newer |
| Network | Not needed by UILens. Your own dependencies may need it |

## Install

1. Use a matching arm64 ZIP and `SHA256SUMS` from a trusted [release](https://github.com/uilens/uilens-swift/releases) when available. The first alpha is still a candidate. You can also [build locally](release.md#build-a-candidate) and use the pair from `.build/package`. In their directory run

   ```bash
   shasum -a 256 -c SHA256SUMS
   ```

2. Only continue on `OK`. Unpack the ZIP and move the complete `UILens.app` to `/Applications` or another location you control. Keep the helper and SDK inside it.
3. Open it. macOS will stop it the first time; see below.
4. Add the bundled CLI to this shell. Adjust the path if you moved the app elsewhere.

   ```bash
   export PATH="/Applications/UILens.app/Contents/Helpers:$PATH"
   command -v uilens
   uilens --help
   ```

### The first start

**This build is not notarized.** It has an ad-hoc signature: macOS can tell that the files were not changed after signing, but not who made them, and Apple has not scanned them. After a download with a browser, macOS therefore refuses the first start and says that it cannot check the application for malicious software.

If you trust the source and the checksum matches, approve this one application:

1. Try to open UILens, then choose **Done** in the message, not **Move to Trash**.
2. Open **System Settings → Privacy & Security** and scroll down to the message about UILens.
3. Choose **Open Anyway**, then confirm.

Apple describes the same steps in [Open a Mac app from an unknown developer](https://support.apple.com/en-us/102445) (checked in December 2026). The approval holds for this version; the next alpha asks again. A Mac managed by an organization may not offer the button.

Leave Gatekeeper on, and do not remove the quarantine mark by hand: the approval above is enough and covers only UILens. If you would rather not approve it, build it yourself with `scripts/package-app.sh`.

## Connect a project

Follow the [integration runbook](integration.md) for preflight, a real component and release checks. Choose **New Project…** in UILens and pick its folder, drop the folder on that window, or run in the root of your project:

```bash
uilens init
```

```bash
uilens open
```

Both show what they will add and ask first. They write `uilens.json`, the development-only `UILensPreview` directory and the ignored `.uilens` directory. Your components do not depend on any of them. `open` builds the preview host, not your application, and shows its stories in the desktop.

## Remove

From a project, before you delete the application: this shows what `init` added, asks, and removes it, except files you changed. [Undo](onboarding.md#undo) says how to do it by hand.

```bash
uilens init --remove
```

From the Mac: quit UILens, delete `UILens.app` and remove any persistent PATH entry or link you created, then its builds of preview hosts, its saved state and what macOS keeps for the application. The first command lists them, the others remove them. `dev.uilens.preview.*` holds the window positions of generated Xcode preview hosts. The host of a Swift package keeps its own in `~/Library/Preferences/<Name>Preview.plist`, such as `CleanKitPreview.plist`; delete that one by hand. Some versions of the Swift compiler also keep expanded macros in `swift-generated-sources` in the temporary directory, for every project they build; those files are not UILens's to delete.

```bash
ls -d ~/Library/*/io.github.uilens.desktop* ~/Library/Preferences/dev.uilens.preview.* ~/Library/Caches/UILens ~/Library/Application\ Support/UILens
```

```bash
defaults delete io.github.uilens.desktop
```

```bash
rm -rf ~/Library/*/io.github.uilens.desktop* ~/Library/Preferences/dev.uilens.preview.* ~/Library/Caches/UILens ~/Library/Application\ Support/UILens
```

## Known limitations of the alpha

- Not notarized, so the first start of every version needs your approval.
- No automatic updates: download the next version yourself.
- The interactive preview is a window of the preview host, not a part of the desktop's window.
- A preview host built for iOS runs in the Simulator, not on a device. You touch its story there; the desktop shows a still image.
- Views in an application target cannot be previewed; they have to be in a framework or a package.
- Profiling numbers from the Simulator say nothing about a device, and no metric is a GPU time; see [Profiling](profiling.md#reading-the-numbers).
- Checked on macOS 27 and the iOS 27.1 Simulator only. iPadOS was checked on the unfolded iPhone Duo, not on an iPad.
- Projects connected with this version may have to be connected again with a later alpha.
- Another process of the same macOS user is not kept away from the preview host; see [Transport](architecture.md#transport).
