// swift-tools-version: 6.0
import PackageDescription

// Development-only: stories for the existing DesignSystemKit with the catalog app and the preview
// host that show them.
// Production code depends on DesignSystemKit alone and never sees this package.
let package = Package(
    name: "DesignSystemStories",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "DesignSystemStories", targets: ["DesignSystemStories"]),
        .executable(name: "DesignSystemCatalog", targets: ["DesignSystemCatalog"]),
        .executable(name: "DesignSystemPreview", targets: ["DesignSystemPreview"]),
    ],
    dependencies: [
        .package(name: "uilens-swift", path: "../../.."),
        .package(name: "DesignSystemKit", path: "../Kit"),
    ],
    targets: [
        .target(name: "DesignSystemStories", dependencies: [
            .product(name: "UILensRuntime", package: "uilens-swift"),
            .product(name: "DesignSystemKit", package: "DesignSystemKit"),
            .product(name: "DesignSystemAppKit", package: "DesignSystemKit", condition: .when(platforms: [.macOS])),
        ]),
        .executableTarget(name: "DesignSystemCatalog", dependencies: [
            "DesignSystemStories",
            .product(name: "UILensDesktop", package: "uilens-swift", condition: .when(platforms: [.macOS])),
        ]),
        // The host UILens Desktop builds and starts for this project (uilens.json).
        .executableTarget(name: "DesignSystemPreview", dependencies: [
            "DesignSystemStories",
            .product(name: "UILensPreview", package: "uilens-swift"),
        ]),
        .testTarget(name: "DesignSystemStoriesTests", dependencies: [
            "DesignSystemStories",
            .product(name: "UILensManager", package: "uilens-swift"),
            .product(name: "UILensTesting", package: "uilens-swift"),
        ]),
    ]
)
