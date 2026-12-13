// swift-tools-version: 6.0
import PackageDescription

// A stand-in for a customer's existing component modules. They never depend on UILens: stories
// live in a separate development-only package (../Stories).
// Interface Builder files are compiled per platform family by ibtool, so AppKit nibs live in their
// own macOS-only target; the UIKit framework with its XIB and storyboard is in ../iOS.
let package = Package(
    name: "DesignSystemKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "DesignSystemKit", targets: ["DesignSystemKit"]),
        .library(name: "DesignSystemAppKit", targets: ["DesignSystemAppKit"]),
    ],
    targets: [
        .target(name: "DesignSystemKit"),
        .target(name: "DesignSystemAppKit", resources: [.process("Resources")]),
    ]
)
