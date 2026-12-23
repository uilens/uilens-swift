# Release

Nothing here publishes by itself. A release needs the owner's explicit word for that version.

## Build a candidate

```bash
scripts/package-app.sh
```

It writes to `.build/package`:

- `UILens.app` — the desktop, `Contents/Helpers/uilens` and `Contents/Resources/SDK`;
- `UILens-<version>-macos-arm64.zip` and `SHA256SUMS`.

The version and the protocol come from `Sources/UILensProtocol/Handshake.swift` (`scripts/version.sh`); change them there only. `Info.plist` records the commit as `UILensCommit`, with `-dirty` when the checkout had changes. The same commit with the same Xcode gives the same application in any directory. The ZIP also records the owner of the files, so its checksum may differ between Macs.

Signing is ad hoc (`codesign -s -`). No identity of the keychain is used, and there is no notarization. Changing that needs an Apple Developer account and the owner's decision.

## Check a candidate

```bash
scripts/check-sdk.sh .build/package/UILens.app/Contents/Resources/SDK
```

```bash
scripts/e2e-desktop.sh --require-all
```

The first builds the SDK with the network blocked and empty caches. The second unpacks the ZIP into a temporary directory and goes through launch, `init`, `build`, `open`, an edit, a broken source, a killed host, `profile`, `test`, hosts that break the protocol, release isolation, quit and removal. Without `--require-all` it reports a stage that a build cannot do yet as NOT RUN and succeeds.

The **Alpha candidate** workflow does all of this on a hosted runner, for a version tag or by hand, and keeps the ZIP and the checksum as the artifact `UILens-candidate`. Its token can only read.

## Publish, after the owner's approval

1. Settle what the notes in `docs/releases/` say about this build, and that the repository has a licence.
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
   gh release create v0.1.0-alpha.1 candidate/UILens-0.1.0-alpha.1-macos-arm64.zip candidate/SHA256SUMS --repo uilens/uilens-swift --target <commit> --prerelease --title "UILens 0.1.0-alpha.1" --notes-file docs/releases/0.1.0-alpha.1.md
   ```

To withdraw it: `gh release delete v0.1.0-alpha.1 --cleanup-tag`. Copies that people already downloaded stay with them.
