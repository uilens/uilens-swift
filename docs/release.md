# Release

Nothing here publishes by itself. A release needs the owner's explicit word for that version.

## Build a candidate

```bash
git status --short
swift --version
xcodebuild -version
swift package resolve --force-resolved-versions
swift test -j 4
scripts/package-app.sh
(cd .build/package && shasum -a 256 -c SHA256SUMS)
codesign --verify --deep --strict .build/package/UILens.app
.build/package/UILens.app/Contents/Helpers/uilens --help
```

Start from a clean checkout on [a supported Mac](install.md#requirements). Stop on failures or changed pins. Source builds may need network access for the pinned pixel-diff checkout and binary. Packaging writes to `.build/package`:

- `UILens.app` — the desktop, `Contents/Helpers/uilens`, `Contents/Resources/SDK` and `Contents/Resources/Licenses`;
- `UILens-<version>-macos-arm64.zip` and `SHA256SUMS`.

The version and the protocol come from `Sources/UILensProtocol/Handshake.swift` (`scripts/version.sh`); change them there only. `Info.plist` records the commit as `UILensCommit`, with `-dirty` when the checkout had changes. The same commit with the same Xcode gives the same application in any directory. The ZIP also records the owner of the files, so its checksum may differ between Macs.

Signing is ad hoc (`codesign -s -`). No identity of the keychain is used, and there is no notarization. Changing that needs an Apple Developer account and the owner's decision.

The ZIP checksum detects a difference from the supplied archive digest. Obtain it through a trusted channel. Ad-hoc verification checks the signed bundle for changes. It establishes no publisher identity. Developer ID signing would identify the publisher and notarization would require a separate submission to Apple. Neither happens here. The SDK digest in `sdk.json` is a separate cache key.

## Check a candidate

```bash
scripts/check-sdk.sh .build/package/UILens.app/Contents/Resources/SDK
```

```bash
scripts/check-release-isolation.sh Samples/CleanPackage
scripts/e2e-desktop.sh --require-all
```

The first builds the SDK with the network blocked and empty caches. The isolation check builds the production sample in Release and inspects its dependencies and artifacts. Reserve an interactive Mac for the last command. It unpacks the ZIP into a temporary directory and goes through launch, `init`, `build`, `open`, an edit, a broken source, a killed host, `profile`, `test`, hosts that break the protocol, release isolation, quit and removal. Without `--require-all` it reports a stage that a build cannot do yet as NOT RUN and succeeds.

The [Alpha candidate workflow](../.github/workflows/alpha.yml) builds and checks the candidate on a hosted runner, for a version tag or by hand, and keeps the ZIP and the checksum as the artifact `UILens-candidate`. Its token can only read.

## Publish, after the owner's approval

1. Match `v$(scripts/version.sh)` to the exact clean candidate commit. SwiftPM resolves the root manifest from this tag, so the same tag and ZIP must describe the same SDK. Never move a published tag. Verify a [pinned consumer](integration.md#pin-a-source-release) against that revision. Settle what the notes in `docs/releases/` say about this build.
2. Take the files of the green workflow run rather than a local build:

   ```bash
   gh run download <run-id> --repo uilens/uilens-swift --name UILens-candidate --dir candidate
   ```

3. Compare them, and check that `UILensCommit` in the application is the commit to release:

   ```bash
   (cd candidate && shasum -a 256 -c SHA256SUMS)
   ```

4. Publish as a prerelease:

   ```bash
   gh release create v0.1.0-alpha.1 candidate/UILens-0.1.0-alpha.1-macos-arm64.zip candidate/SHA256SUMS --repo uilens/uilens-swift --verify-tag --prerelease --title "UILens 0.1.0-alpha.1" --notes-file docs/releases/0.1.0-alpha.1.md
   ```

To withdraw an approved release, coordinate a notice and a replacement version with the owner. Preserve the Git tag for pinned consumers. Copies already downloaded stay with their users.
