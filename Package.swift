// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "UILensSwift",
    // The floor comes from Observation (@Observable). Only the hosts listed in toolchain.md are
    // runtime-verified; older OS versions are compile-checked only.
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "UILensCore", targets: ["UILensCore"]),
        .library(name: "UILensRuntime", targets: ["UILensRuntime"]),
        .library(name: "UILensManager", targets: ["UILensManager"]),
        .library(name: "UILensDesktop", targets: ["UILensDesktop"]),
        .library(name: "UILensMobile", targets: ["UILensMobile"]),
        .library(name: "UILensTesting", targets: ["UILensTesting"]),
        .executable(name: "uilens", targets: ["UILensCLI"]),
    ],
    dependencies: [
        // Screenshot comparison for goldens (approved by the creator). macOS only: iOS captures
        // are compared on the Mac by the probe.
        .package(url: "https://github.com/pyrlyn/pixel-diff", exact: "0.1.1"),
    ],
    targets: [
        // Mirrors uilens-core: model and index schema only, no Apple UI framework imports.
        .target(name: "UILensCore"),
        // Mirrors uilens-runtime: story DSL, observable args, registry and the native hosts.
        .target(name: "UILensRuntime", dependencies: ["UILensCore"]),
        // Mirrors uilens-manager: the catalog UI in SwiftUI.
        .target(name: "UILensManager", dependencies: ["UILensCore", "UILensRuntime"]),
        // Mirrors uilens-desktop: the macOS application shell.
        .target(name: "UILensDesktop", dependencies: ["UILensCore", "UILensRuntime", "UILensManager"]),
        // The iPhone and iPad application shell.
        .target(name: "UILensMobile", dependencies: ["UILensCore", "UILensRuntime", "UILensManager"]),
        // Mode B: watch, rebuild, relaunch. Foundation only, so the CLI never links SwiftUI.
        .target(name: "UILensWatch", dependencies: ["UILensCore"]),
        // Mirrors uilens-annotations plus the snapshot half of uilens-desktop: `.stories(...)` and
        // story goldens for Swift Testing. Linked by test targets only.
        .target(name: "UILensTesting", dependencies: [
            "UILensCore", "UILensRuntime",
            .target(name: "UILensGoldens", condition: .when(platforms: [.macOS])),
            .product(name: "PixelDiffXCTest", package: "pixel-diff", condition: .when(platforms: [.macOS])),
        ]),
        // Golden comparison on the Mac, shared by snapshot tests and the probe.
        .target(name: "UILensGoldens", dependencies: [
            "UILensCore",
            .product(name: "PixelDiff", package: "pixel-diff", condition: .when(platforms: [.macOS])),
        ]),
        // Mirrors uilens-junit: a thin adapter from swift test / xcodebuild to KMP `TestEvent`s.
        .target(name: "UILensTestProbe", dependencies: [
            "UILensCore", "UILensWatch", .target(name: "UILensGoldens", condition: .when(platforms: [.macOS])),
        ]),
        // The `uilens` command (KMP's Gradle tasks): `uilens watch`, `uilens test`.
        .executableTarget(name: "UILensCLI", dependencies: ["UILensCore", "UILensWatch", "UILensTestProbe"]),
        .testTarget(name: "UILensTestProbeTests", dependencies: ["UILensTestProbe", "UILensCore"]),
        .testTarget(name: "UILensWatchTests", dependencies: ["UILensWatch"]),
        .testTarget(name: "UILensCoreTests", dependencies: ["UILensCore"], resources: [.copy("Resources")]),
        .testTarget(name: "UILensRuntimeTests", dependencies: ["UILensRuntime", "UILensManager"]),
    ]
)
