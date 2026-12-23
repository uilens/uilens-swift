# Toolchain

Checked on the host below. Older OS versions are compile-checked against the deployment floor only.

| Item | Version checked |
| --- | --- |
| Xcode | 27.3 (27C47) |
| Swift | 6.4.4 (swiftlang-6.4.4.3.6), language mode 6 |
| macOS host | 27.0.1 (26A434), arm64 |
| iOS Simulator runtime | iOS 27.1 (24A94425), used from T3; its only device type is iPhone Duo |
| Deployment floor | macOS 14, iOS 17 (Observation) |

| Program | How to install | Why here | Source |
| --- | --- | --- | --- |
| Xcode (Swift, SwiftPM, ibtool, simctl) | App Store / developer.apple.com | Build, nib compilation, simulator | https://developer.apple.com/xcode/ |
| xcodegen 2.48.0 | mise (`mise.toml`) | Generates the iOS host (T3), the Xcode sample (T9.3) and the iOS host of the profiler tests (T10.1) | https://github.com/yonaskolb/XcodeGen |
| cue 0.18.0 | mise (`mise.toml`) | Generates `.github/workflows/*.yml` from `ci/*.cue` (T5) | https://github.com/cue-lang/cue |
| python3 (Command Line Tools) | with Xcode | Helpers of the scripts: end-to-end checks, a host that misbehaves, measurements | https://www.python.org |
| GitHub Actions (`macos-latest`, arm64) | — | CI on free hosted runners (T5) | https://docs.github.com/actions |

## SwiftPM

| Package | Where | Source | Why here |
| --- | --- | --- | --- |
| swift-testing (toolchain) | global | https://github.com/swiftlang/swift-testing | Unit tests, and the JSON event stream the probe reads |
| pixel-diff 0.1.1 (`PixelDiff`, `PixelDiffXCTest`) | local | https://github.com/pyrlyn/pixel-diff | Golden comparison and expected/actual/diff images, macOS only (T5) |

## GitHub Actions

| Action | Where | Source | Why here |
| --- | --- | --- | --- |
| actions/checkout@v7 | CI | https://github.com/actions/checkout | Checkout |
| jdx/mise-action@v5 | CI | https://github.com/jdx/mise-action | Installs the tools `mise.toml` pins |
| actions/upload-artifact@v7 | CI | https://github.com/actions/upload-artifact | Snapshot artifacts of a failed run, the alpha candidate |

Approved but not yet added: swift-syntax (macros, T7).
