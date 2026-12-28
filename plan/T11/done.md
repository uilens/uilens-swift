# T11. Distribution and integration checks

Based on `8e8e1ca5aa5cd50e9cb1105c71b204836e4f98be`. Commit `3082d8c` reuses the SDK metadata reader for fallback. The [runbook](../../docs/integration.md) covers installed Desktop, offline and tagged SwiftPM dependencies, production checks and removal.

## Local evidence

Apple silicon, macOS 27.0.1, Xcode 27.3, Swift 6.4.4. Candidate 0.1.0-alpha.1, protocol 1.0, pixel-diff 0.1.1. Tests ran in this worktree with local edits.

- The new test failed twice before the fix. Both an incompatible major and a malformed digest were accepted. A packaged CLI with an unavailable SDK also built using a copy marked 2.0. After the fix that build failed and the bundled SDK restored the missing copy.
- `swift test --skip-build --no-parallel --filter 'UILensProjectTests\.(HostBuildTests|OnboardingTests)|UILensProtocolTests'` covered 25 project tests and 11 protocol tests. All passed.
- `scripts/package-app.sh`, ZIP checksum, ad-hoc signature verification and `scripts/check-sdk.sh` passed. Both SDK products built with network blocked and empty caches in 19 seconds.
- Outside the checkout, the extracted helper ran help, dry run, init twice, doctor, build, repeat build, test and removal on a copy of CleanPackage with a PriceTag story. One test passed. The second build reused the host. Removal kept the edited story. The manifest and production sources matched the original. `scripts/check-release-isolation.sh` passed on both baseline and connected packages.
- A disposable local Git mirror tagged at the base commit resolved the exact candidate version. The separate SwiftPM consumer built CleanKitPreview and passed one test with forced resolved versions. Neither Desktop nor CLI was built in that consumer. The remote had no version tag during verification.

Interactive Desktop, reload, Xcode framework and Simulator acceptance, the full suite, Developer ID, notarization and publication were outside this check. See the [release gates](../../docs/release.md).
