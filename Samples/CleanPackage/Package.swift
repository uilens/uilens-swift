// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CleanKit",
    platforms: [.macOS(.v14)],
    products: [.library(name: "CleanKit", targets: ["CleanKit"])],
    targets: [
        .target(name: "CleanKit"),
        .testTarget(name: "CleanKitTests", dependencies: ["CleanKit"]),
    ]
)
