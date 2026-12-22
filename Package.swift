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
        // What a project's development-only preview host links.
        .library(name: "UILensPreview", targets: ["UILensPreview"]),
        .executable(name: "uilens", targets: ["UILensCLI"]),
        // The prebuilt desktop. It links no project code and loads none.
        .executable(name: "UILensApp", targets: ["UILensApp"]),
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
        .target(name: "UILensManager", dependencies: ["UILensCore", "UILensRuntime", "UILensProtocol", "UILensProfile"]),
        // Mirrors uilens-desktop: the macOS application shell.
        .target(name: "UILensDesktop", dependencies: ["UILensCore", "UILensRuntime", "UILensManager"]),
        // The iPhone and iPad application shell.
        .target(name: "UILensMobile", dependencies: ["UILensCore", "UILensRuntime", "UILensManager"]),
        // The desktop–host contract: messages, framing, negotiation, profile schema. Pure Foundation.
        .target(name: "UILensProtocol", dependencies: ["UILensCore"]),
        // Unix socket connection between the desktop and a host it launched.
        .target(name: "UILensTransport", dependencies: ["UILensCore", "UILensProtocol"]),
        // Statistics, comparison, budgets and export of profile reports. No measuring.
        .target(name: "UILensProfile", dependencies: ["UILensCore", "UILensProtocol"]),
        // Measures stories inside the preview host process.
        .target(name: "UILensProfiler", dependencies: ["UILensCore", "UILensRuntime", "UILensProtocol"]),
        // The preview host scene a project's development-only target opens.
        .target(name: "UILensPreview", dependencies: ["UILensCore", "UILensRuntime", "UILensProtocol", "UILensTransport", "UILensProfiler"]),
        // `uilens.json`, project detection, onboarding plan, host builds and their cache.
        .target(name: "UILensProject", dependencies: ["UILensCore", "UILensProtocol", "UILensWatch", "UILensTestProbe"]),
        .executableTarget(name: "UILensApp", dependencies: [
            "UILensCore", "UILensRuntime", "UILensManager", "UILensDesktop", "UILensProtocol", "UILensTransport", "UILensProfile", "UILensProject", "UILensWatch", "UILensTestProbe",
        ]),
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
        .executableTarget(name: "UILensCLI", dependencies: [
            "UILensCore", "UILensWatch", "UILensTestProbe", "UILensProtocol", "UILensTransport", "UILensProfile", "UILensProject",
        ]),
        .testTarget(name: "UILensTestProbeTests", dependencies: ["UILensTestProbe", "UILensCore"]),
        .testTarget(name: "UILensWatchTests", dependencies: ["UILensWatch"]),
        .testTarget(name: "UILensCoreTests", dependencies: ["UILensCore"], resources: [.copy("Resources")]),
        .testTarget(name: "UILensRuntimeTests", dependencies: ["UILensRuntime", "UILensManager"]),
        .testTarget(name: "UILensProtocolTests", dependencies: ["UILensProtocol", "UILensCore"]),
        .testTarget(name: "UILensTransportTests", dependencies: ["UILensTransport", "UILensProtocol"]),
        .testTarget(name: "UILensAppTests", dependencies: ["UILensApp", "UILensManager", "UILensProtocol", "UILensProject", "UILensTransport", "UILensWatch"]),
        .testTarget(name: "UILensProfileTests", dependencies: ["UILensProfile", "UILensProtocol", "UILensManager"]),
        .testTarget(name: "UILensProfilerTests", dependencies: ["UILensProfiler", "UILensProfile", "UILensRuntime", "UILensProfilerFixtures", "UILensProfilerHarness"]),
        // Stories with a known cost and a window to show them in, for the profiler's tests and harness.
        .target(name: "UILensProfilerFixtures", dependencies: ["UILensCore", "UILensProtocol", "UILensRuntime", "UILensProfiler"], path: "Tests/UILensProfilerFixtures"),
        // `swift run UILensProfilerHarness`: profiles a fixture in a real application and prints the report.
        .executableTarget(name: "UILensProfilerHarness", dependencies: ["UILensCore", "UILensProtocol", "UILensRuntime", "UILensProfiler", "UILensProfilerFixtures"], path: "Tests/UILensProfilerHarness"),
        .testTarget(name: "UILensProjectTests", dependencies: ["UILensProject"]),
    ]
)
