// swift-tools-version: 6.0
// Manifest of the SDK that UILens.app carries (Contents/Resources/SDK). scripts/make-sdk.sh copies it
// with the sources of every target named here. It lists only what a project's development-only
// preview and test targets compile, and depends on nothing that has to be downloaded.
import PackageDescription

let package = Package(
    name: "UILensSwift",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        // Runtime and Core are listed because stories import them directly.
        .library(name: "UILensPreview", targets: ["UILensPreview", "UILensRuntime", "UILensCore"]),
        .library(name: "UILensTesting", targets: ["UILensTesting", "UILensRuntime", "UILensCore"]),
    ],
    dependencies: [.package(name: "pixel-diff", path: "Vendor/pixel-diff")],
    targets: [
        .target(name: "UILensCore"),
        .target(name: "UILensRuntime", dependencies: ["UILensCore"]),
        .target(name: "UILensProtocol", dependencies: ["UILensCore"]),
        .target(name: "UILensTransport", dependencies: ["UILensCore", "UILensProtocol"]),
        .target(name: "UILensProfiler", dependencies: ["UILensCore", "UILensRuntime", "UILensProtocol"]),
        .target(name: "UILensPreview", dependencies: ["UILensCore", "UILensRuntime", "UILensProtocol", "UILensTransport", "UILensProfiler"]),
        .target(name: "UILensGoldens", dependencies: [
            "UILensCore",
            .product(name: "PixelDiff", package: "pixel-diff", condition: .when(platforms: [.macOS])),
        ]),
        .target(name: "UILensTesting", dependencies: [
            "UILensCore", "UILensRuntime",
            .target(name: "UILensGoldens", condition: .when(platforms: [.macOS])),
            .product(name: "PixelDiffXCTest", package: "pixel-diff", condition: .when(platforms: [.macOS])),
        ]),
    ]
)
