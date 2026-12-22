// swift-tools-version: 6.0
import PackageDescription

// Development-only: stories for the existing DesignSystemKit and the catalog app that shows them.
// Production code depends on DesignSystemKit alone and never sees this package.
let package = Package(
    name: "DesignSystemStories",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "DesignSystemStories", targets: ["DesignSystemStories"]),
        .executable(name: "DesignSystemCatalog", targets: ["DesignSystemCatalog"]),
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
        .testTarget(name: "DesignSystemStoriesTests", dependencies: [
            "DesignSystemStories",
            .product(name: "UILensManager", package: "uilens-swift"),
            .product(name: "UILensTesting", package: "uilens-swift"),
        ]),
    ]
)
