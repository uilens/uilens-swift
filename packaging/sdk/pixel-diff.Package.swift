// swift-tools-version: 6.0
// SPDX-License-Identifier: Apache-2.0
//
// pixel-diff (https://github.com/pyrlyn/pixel-diff), vendored by UILens. This manifest is changed from
// the original: it takes the prebuilt core from this directory instead of downloading it, and leaves
// out the command line tool and the tests. The sources and the core are unchanged; see LICENSE.
import PackageDescription

let package = Package(
    name: "PixelDiff",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "PixelDiff", targets: ["PixelDiff"]),
        .library(name: "PixelDiffXCTest", targets: ["PixelDiffXCTest"]),
    ],
    targets: [
        .binaryTarget(name: "CPixelDiff", path: "CPixelDiff.xcframework"),
        .target(name: "PixelDiff", dependencies: ["CPixelDiff"], path: "swift/Sources/PixelDiff"),
        .target(name: "PixelDiffXCTest", dependencies: ["PixelDiff"], path: "swift/Sources/PixelDiffXCTest"),
    ]
)
