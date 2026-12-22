#if os(macOS)
import Foundation
@testable import UILensProject

/// A temporary directory that goes away with the test.
final class Sandbox {
    /// Without symbolic links, so paths compare as text.
    let url: URL
    /// UILens's own caches for this test run, away from the user's.
    private static let state: URL = {
        let state = FileManager.default.temporaryDirectory.appendingPathComponent("uilens-test-state-\(ProcessInfo.processInfo.processIdentifier)")
        setenv("UILENS_STATE_DIR", state.path, 1)
        atexit { try? FileManager.default.removeItem(at: Sandbox.state) }
        return state
    }()

    init() throws {
        _ = Self.state
        let made = FileManager.default.temporaryDirectory.appendingPathComponent("uilens-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
        url = URL(fileURLWithPath: Project.realPath(made.path)!)
    }
    deinit { try? FileManager.default.removeItem(at: url) }

    func write(_ files: [String: String], in directory: String = "") throws {
        for (path, text) in files {
            let file = url.appendingPathComponent(directory).appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
    }
    func read(_ path: String) throws -> String { try String(contentsOf: url.appendingPathComponent(path), encoding: .utf8) }
    func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: url.appendingPathComponent(path).path) }

    /// Every file and directory with its content, to prove that nothing else changed.
    func snapshot(of directory: String = "") throws -> [String: String] {
        let base = url.appendingPathComponent(directory)
        var found: [String: String] = [:]
        for case let path as String in FileManager.default.enumerator(atPath: base.path)! {
            var isDirectory: ObjCBool = false
            FileManager.default.fileExists(atPath: base.appendingPathComponent(path).path, isDirectory: &isDirectory)
            found[path] = isDirectory.boolValue ? "directory" : try Data(contentsOf: base.appendingPathComponent(path)).base64EncodedString()
        }
        return found
    }
}

enum Fixture {
    static let package: [String: String] = [
        "Package.swift": """
            // swift-tools-version: 6.0
            import PackageDescription
            let package = Package(name: "Small Kit", platforms: [.macOS(.v14), .iOS(.v17)],
                products: [.library(name: "SmallKit", targets: ["SmallKit"])],
                targets: [.target(name: "SmallKit", dependencies: ["Tokens"]), .target(name: "Tokens"), .target(name: "Unrelated")])
            """,
        "Sources/SmallKit/Badge.swift": "import SwiftUI\nimport Tokens\npublic struct Badge: View {\n    public init() {}\n    public var body: some View { Text(\"Badge\").padding(spacing) }\n}\n",
        "Sources/Tokens/Tokens.swift": "import CoreGraphics\npublic let spacing: CGFloat = 8\n",
        "Sources/Unrelated/Unrelated.swift": "public let unrelated = 1\n",
        ".gitignore": ".build\n",
    ]

    /// The part of the SDK that generated files use, so that a test build takes seconds and needs
    /// no network.
    static let sdkFiles: [String: String] = [
        "Package.swift": """
            // swift-tools-version: 6.0
            import PackageDescription
            let package = Package(name: "UILensSwift", platforms: [.macOS(.v14), .iOS(.v17)],
                products: [.library(name: "UILensPreview", targets: ["UILensPreview", "UILensRuntime"]), .library(name: "UILensTesting", targets: ["UILensTesting"])],
                targets: [.target(name: "UILensRuntime"), .target(name: "UILensPreview", dependencies: ["UILensRuntime"]), .target(name: "UILensTesting", dependencies: ["UILensRuntime"])])
            """,
        "Sources/UILensRuntime/Runtime.swift": """
            import SwiftUI
            @MainActor public protocol UILensStoriesType { static var title: String { get }; @StoriesBuilder static var stories: [Story] { get } }
            @resultBuilder public enum StoriesBuilder { public static func buildBlock(_ stories: Story...) -> [Story] { stories } }
            @MainActor public struct Arg<Value> { public var value: Value }
            @MainActor public struct StoryContext {
                public func arg<Value>(_ name: String, _ value: Value) -> Arg<Value> { Arg(value: value) }
                public func action(_ name: String) -> () -> Void { {} }
            }
            @MainActor public struct Story { public init(_ name: String, _ body: @escaping @MainActor (StoryContext) -> AnyView) {} }
            @MainActor public func swiftUI(@ViewBuilder _ content: () -> some View) -> AnyView { AnyView(content()) }
            """,
        "Sources/UILensPreview/Scene.swift": """
            import SwiftUI
            import UILensRuntime
            public struct PreviewHostScene: Scene {
                public init(_ title: String, stories: [any UILensStoriesType.Type]) {}
                public var body: some Scene { WindowGroup { Text("") } }
            }
            """,
        "Sources/UILensTesting/Testing.swift": "import UILensRuntime\n",
        "sdk.json": #"{"version": "9.9.9", "protocol": "1.0", "sha256": "\#(String(repeating: "a", count: 64))"}"#,
    ]

    static func sdk(in sandbox: Sandbox) throws -> BundledSDK {
        try sandbox.write(sdkFiles, in: "sdk")
        return try BundledSDK.locate(environment: [BundledSDK.variable: sandbox.url.appendingPathComponent("sdk").path])
    }

    /// An application and a framework, as Xcode 16 and newer write them.
    static func xcode(frameworks: [String] = ["ShopUI"]) -> [String: String] {
        var objects = "", names: [String] = [], groups: [String] = [], products: [String] = []
        for (index, target) in (["Shop"] + frameworks).enumerated() {
            let id = { (kind: Int) in String(format: "A%02d%021d", kind, index) }
            let isApp = index == 0
            objects += """
                \(id(1)) = {isa = PBXNativeTarget; name = \(target); productName = \(target); productType = "com.apple.product-type.\(isApp ? "application" : "framework")"; buildConfigurationList = \(id(2)); buildPhases = (\(id(5)), ); buildRules = (); dependencies = (); fileSystemSynchronizedGroups = (\(id(6)), ); productReference = \(id(7)); };
                \(id(2)) = {isa = XCConfigurationList; buildConfigurations = (\(id(3)), \(id(4)), ); defaultConfigurationName = Release; };
                \(id(3)) = {isa = XCBuildConfiguration; name = Debug; buildSettings = { PRODUCT_NAME = "$(TARGET_NAME)"; PRODUCT_BUNDLE_IDENTIFIER = test.\(target); GENERATE_INFOPLIST_FILE = YES; }; };
                \(id(4)) = {isa = XCBuildConfiguration; name = Release; buildSettings = { PRODUCT_NAME = "$(TARGET_NAME)"; PRODUCT_BUNDLE_IDENTIFIER = test.\(target); GENERATE_INFOPLIST_FILE = YES; }; };
                \(id(5)) = {isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0; };
                \(id(6)) = {isa = PBXFileSystemSynchronizedRootGroup; path = \(target); sourceTree = "<group>"; };
                \(id(7)) = {isa = PBXFileReference; explicitFileType = "\(isApp ? "wrapper.application" : "wrapper.framework")"; includeInIndex = 0; path = \(target).\(isApp ? "app" : "framework"); sourceTree = BUILT_PRODUCTS_DIR; };

                """
            names.append(id(1)); groups.append(id(6)); products.append(id(7))
        }
        let settings = "SDKROOT = macosx; MACOSX_DEPLOYMENT_TARGET = 14.0; SWIFT_VERSION = 6.0; CODE_SIGN_IDENTITY = \"-\"; CODE_SIGN_STYLE = Manual; ONLY_ACTIVE_ARCH = YES; "
        var files = [
            "Shop.xcodeproj/project.pbxproj": """
                // !$*UTF8*$!
                { archiveVersion = 1; classes = {}; objectVersion = 77; rootObject = B00000000000000000000001;
                objects = {
                \(objects)
                B00000000000000000000001 = {isa = PBXProject; attributes = {}; buildConfigurationList = B00000000000000000000002; compatibilityVersion = "Xcode 16.0"; mainGroup = B00000000000000000000005; productRefGroup = B00000000000000000000006; projectDirPath = ""; projectRoot = ""; targets = (\(names.joined(separator: ", ")), ); };
                B00000000000000000000002 = {isa = XCConfigurationList; buildConfigurations = (B00000000000000000000003, B00000000000000000000004, ); defaultConfigurationName = Release; };
                B00000000000000000000003 = {isa = XCBuildConfiguration; name = Debug; buildSettings = { \(settings)}; };
                B00000000000000000000004 = {isa = XCBuildConfiguration; name = Release; buildSettings = { \(settings)}; };
                B00000000000000000000005 = {isa = PBXGroup; children = (\(groups.joined(separator: ", ")), B00000000000000000000006, ); sourceTree = "<group>"; };
                B00000000000000000000006 = {isa = PBXGroup; name = Products; children = (\(products.joined(separator: ", ")), ); sourceTree = "<group>"; };
                }; }
                """,
            "Shop/App.swift": "import SwiftUI\n@main struct ShopApp: App { var body: some Scene { WindowGroup { Text(\"Shop\") } } }\n",
        ]
        for name in frameworks { files["\(name)/View.swift"] = "import SwiftUI\npublic struct \(name)View: View { public init() {}; public var body: some View { Text(\"9.99\") } }\n" }
        return files
    }

    /// A package with a host that needs no SDK, already described by `uilens.json`.
    static func hosted(in sandbox: Sandbox) throws -> HostBuilder {
        try sandbox.write([
            "Package.swift": "// swift-tools-version: 6.0\nimport PackageDescription\nlet package = Package(name: \"Kit\", products: [.library(name: \"Kit\", targets: [\"Kit\"])], targets: [.target(name: \"Kit\")])\n",
            "Sources/Kit/Kit.swift": "public let answer = 42\n",
            "UILensPreview/Package.swift": "// swift-tools-version: 6.0\nimport PackageDescription\nlet package = Package(name: \"KitPreview\", dependencies: [.package(name: \"Kit\", path: \"..\")], targets: [.executableTarget(name: \"KitPreview\", dependencies: [.product(name: \"Kit\", package: \"Kit\")])])\n",
            "UILensPreview/Sources/KitPreview/main.swift": "import Kit\nprint(answer)\n",
            "uilens.json": #"{"schemaVersion":1,"name":"Kit","host":{"kind":"swiftpm","package":"UILensPreview","product":"KitPreview"},"watch":["Sources","UILensPreview/Sources"]}"#,
        ], in: "Kit")
        var builder = HostBuilder(project: try Project.load(root: sandbox.url.appendingPathComponent("Kit")))
        builder.buildDirectory = sandbox.url.appendingPathComponent("cache")
        builder.jobs = 4
        return builder
    }
}
#endif
