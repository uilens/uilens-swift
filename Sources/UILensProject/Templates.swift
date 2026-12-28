#if os(macOS)
import Foundation
import UILensCore

/// The files of a development-only preview target. Everything here is plain text, so a plan can
/// show it before anything is written.
struct PreviewTemplate {
    static let directory = "UILensPreview"
    static let sdkPath = ".uilens/sdk/UILensSwift"

    var title: String
    /// Prefix of the generated module names; a Swift identifier.
    var base: String
    var sources: [PreviewSource]
    var platform: ApplePlatform
    var root: URL

    var product: String { base + "Preview" }
    var storiesModule: String { base + "Stories" }
    var modules: [String] { Array(Set(sources.flatMap(\.modules))).sorted() }

    /// The higher of the project's minimum version and the one UILens needs.
    var minimumOS: String {
        let floor = platform == .macOS ? "14.0" : "17.0"
        return sources.compactMap { $0.minimums[platform] }.reduce(floor) { $0.compare($1, options: .numeric) == .orderedAscending ? $1 : $0 }
    }

    // MARK: Swift sources

    func app(importsStories: Bool) -> String {
        """
        \(importsStories ? "import \(storiesModule)\n" : "")import SwiftUI
        import UILensPreview

        /// Development-only: UILens Desktop builds and starts this. The project itself never links it.
        @main
        struct PreviewApp: App {
            var body: some Scene { PreviewHostScene(\(Self.swift(title)), stories: PreviewStories.all) }
        }

        """
    }

    var storyList: String {
        """
        import UILensRuntime

        /// Every story type of this project, in catalog order. UILens finds no views by itself: a type
        /// that is not listed here is not shown.
        @MainActor
        public enum PreviewStories {
            public static let all: [any UILensStoriesType.Type] = [
                ExampleStories.self,
            ]
        }

        """
    }

    var exampleStories: String {
        """
        \(modules.map { "import \($0)\n" }.joined())import SwiftUI
        import UILensRuntime

        /// Shows how a story is written. Put a view of \(modules.joined(separator: ", ")) in place of the sample below,
        /// or add a type like this one per component and list it in PreviewStories.swift.
        enum ExampleStories: UILensStoriesType {
            static let title = "Example"

            static var stories: [Story] {
                Story("Default") { s in
                    let text = s.arg("text", "Replace me with a view of your project")
                    let prominent = s.arg("prominent", false)
                    let onTap = s.action("onTap")
                    return swiftUI {
                        Button(text.value, action: onTap)
                            .font(prominent.value ? .title.bold() : .body)
                            .padding()
                    }
                }
            }
        }

        """
    }

    func tests(importsStories: Bool) -> String {
        """
        import Testing
        import UILensRuntime
        import UILensTesting
        \(importsStories ? "import \(storiesModule)\n" : "")
        @MainActor
        @Suite("Stories")
        struct StoriesTests {
            @Test(.stories("example--default"))
            func everyStoryLoads() {
                let registry = StoryRegistry(PreviewStories.all)
                #expect(registry.issues.isEmpty)
                #expect(registry.stories.allSatisfy { $0.problems.isEmpty })
            }
        }

        """
    }

    // MARK: Package

    var manifest: String {
        var packages: [(name: String, path: String)] = [], products: [String] = []
        for source in sources {
            guard case .product(let package) = source.origin else { continue }
            let path = relative(package.directory)
            if !packages.contains(where: { $0.path == path }) { packages.append((package.name, path)) }
            products.append("            .product(name: \(Self.swift(source.name)), package: \(Self.swift(package.name))),")
        }
        let dependencies = packages.map { "        .package(name: \(Self.swift($0.name)), path: \(Self.swift($0.path)))," }
        return """
        // swift-tools-version: 6.0
        import PackageDescription

        // Development-only: stories of this project and the program that shows them in UILens Desktop.
        // Nothing depends on this package.
        let package = Package(
            name: \(Self.swift(product)),
            platforms: [.macOS(\(Self.swift(minimumOS)))],
            products: [
                .executable(name: \(Self.swift(product)), targets: [\(Self.swift(product))]),
            ],
            dependencies: [
                .package(name: "UILensSwift", path: \(Self.swift("../" + Self.sdkPath))),
        \(dependencies.joined(separator: "\n"))
            ],
            targets: [
                .target(name: \(Self.swift(storiesModule)), dependencies: [
                    .product(name: "UILensPreview", package: "UILensSwift"),
        \(products.joined(separator: "\n"))
                ]),
                .executableTarget(name: \(Self.swift(product)), dependencies: [
                    \(Self.swift(storiesModule)),
                    .product(name: "UILensPreview", package: "UILensSwift"),
                ]),
                .testTarget(name: \(Self.swift(storiesModule + "Tests")), dependencies: [
                    \(Self.swift(storiesModule)),
                    .product(name: "UILensTesting", package: "UILensSwift"),
                ]),
            ]
        )

        """
    }

    var packageFiles: [(path: String, text: String)] {
        [("Package.swift", manifest),
         ("Sources/\(product)/PreviewApp.swift", app(importsStories: true)),
         ("Sources/\(storiesModule)/PreviewStories.swift", storyList),
         ("Sources/\(storiesModule)/ExampleStories.swift", exampleStories),
         ("Tests/\(storiesModule)Tests/StoriesTests.swift", tests(importsStories: true))].map { ("\(Self.directory)/\($0.0)", $0.1) }
    }

    // MARK: Xcode project

    var xcodeFiles: [(path: String, text: String)] {
        [("\(product).xcodeproj/project.pbxproj", XcodeProjectWriter(template: self).text),
         ("\(product).xcodeproj/xcshareddata/xcschemes/\(product).xcscheme", XcodeProjectWriter(template: self).scheme),
         ("App/PreviewApp.swift", app(importsStories: false)),
         ("Stories/PreviewStories.swift", storyList),
         ("Stories/ExampleStories.swift", exampleStories),
         ("Tests/StoriesTests.swift", tests(importsStories: false))].map { ("\(Self.directory)/\($0.0)", $0.1) }
    }

    var bundleId: String { "dev.uilens.preview.\(base.replacingOccurrences(of: "_", with: "-"))" }

    /// From the preview directory to something in the project.
    func relative(_ url: URL) -> String {
        let below = url.standardizedFileURL.path.dropFirst(root.path.count).split(separator: "/").joined(separator: "/")
        return below.isEmpty ? ".." : "../" + below
    }

    /// Names come from other people's manifests, so they are quoted, never pasted.
    static func swift(_ text: String) -> String {
        var out = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\\", "\"": out += "\\\(scalar)"
            case _ where scalar.value < 0x20 || scalar.value == 0x7F: out += "\\u{\(String(scalar.value, radix: 16))}"
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out + "\""
    }

    /// `my-kit 2` → `MyKit2`.
    static func identifier(_ text: String) -> String {
        let words = text.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        let joined = words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
        return joined.first.map { $0.isNumber ? "Kit" + joined : joined } ?? "Project"
    }
}

/// Writes the separate project of an Xcode preview host. It refers to the app's project the way
/// Xcode does for a sub-project, so the app's project file stays as it is. The source folders are
/// synchronized groups: a story file added to `Stories/` needs no project change.
struct XcodeProjectWriter {
    let template: PreviewTemplate

    /// Object IDs only have to be unique within the file; readable ones make a diff readable.
    private func id(_ name: String) -> String { quote("UILENS_" + name) }
    private func quote(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n") + "\""
    }
    private func list(_ ids: [String]) -> String { "(" + ids.map { "\($0), " }.joined() + ")" }

    private struct Framework { var project: XcodeProject; var target: XcodeProject.Target; var index: Int }

    var text: String {
        let t = template
        var projects: [XcodeProject] = [], frameworks: [Framework] = [], packages: [String] = [], products: [String] = []
        for source in t.sources {
            switch source.origin {
            case .framework(let project, let target):
                if !projects.contains(project) { projects.append(project) }
                frameworks.append(Framework(project: project, target: target, index: frameworks.count))
            case .product(let package):
                let path = t.relative(package.directory)
                if !packages.contains(path) { packages.append(path) }
                products.append(source.name)
            }
        }
        packages.insert("../" + PreviewTemplate.sdkPath, at: 0)
        let mac = t.platform == .macOS
        var objects: [String] = []
        func add(_ name: String, _ body: String) { objects.append("\t\t\(id(name)) = {\(body)};") }

        for (n, project) in projects.enumerated() {
            add("PROJECT_FILE_\(n)", "isa = PBXFileReference; lastKnownFileType = \"wrapper.pb-project\"; path = \(quote(t.relative(project.url))); sourceTree = SOURCE_ROOT; ")
            let own = frameworks.filter { $0.project == project }
            add("PRODUCTS_OF_\(n)", "isa = PBXGroup; children = \(list(own.map { id("FRAMEWORK_\($0.index)") })); name = Products; sourceTree = \"<group>\"; ")
            for f in own {
                let portal = "isa = PBXContainerItemProxy; containerPortal = \(id("PROJECT_FILE_\(n)")); remoteInfo = \(quote(f.target.name)); "
                add("TARGET_PROXY_\(f.index)", portal + "proxyType = 1; remoteGlobalIDString = \(quote(f.target.id)); ")
                add("PRODUCT_PROXY_\(f.index)", portal + "proxyType = 2; remoteGlobalIDString = \(quote(f.target.productId ?? "")); ")
                add("FRAMEWORK_\(f.index)", "isa = PBXReferenceProxy; fileType = wrapper.framework; path = \(quote(f.target.productFile ?? f.target.name + ".framework")); "
                    + "remoteRef = \(id("PRODUCT_PROXY_\(f.index)")); sourceTree = BUILT_PRODUCTS_DIR; ")
                for target in ["APP", "TESTS"] {
                    add("\(target)_DEPENDENCY_\(f.index)", "isa = PBXTargetDependency; name = \(quote(f.target.name)); targetProxy = \(id("TARGET_PROXY_\(f.index)")); ")
                    add("\(target)_LINK_\(f.index)", "isa = PBXBuildFile; fileRef = \(id("FRAMEWORK_\(f.index)")); ")
                }
                add("APP_EMBED_\(f.index)", "isa = PBXBuildFile; fileRef = \(id("FRAMEWORK_\(f.index)")); settings = {ATTRIBUTES = (CodeSignOnCopy, RemoveHeadersOnCopy, ); }; ")
            }
        }
        for (n, path) in packages.enumerated() {
            add("PACKAGE_\(n)", "isa = XCLocalSwiftPackageReference; relativePath = \(quote(path)); ")
        }
        for (target, own) in [("APP", ["UILensPreview"] + products), ("TESTS", ["UILensPreview", "UILensTesting"] + products)] {
            for (n, product) in own.enumerated() {
                add("\(target)_PRODUCT_\(n)", "isa = XCSwiftPackageProductDependency; productName = \(quote(product)); ")
                add("\(target)_PRODUCT_LINK_\(n)", "isa = PBXBuildFile; productRef = \(id("\(target)_PRODUCT_\(n)")); ")
            }
            let files = frameworks.map { id("\(target)_LINK_\($0.index)") } + own.indices.map { id("\(target)_PRODUCT_LINK_\($0)") }
            add("\(target)_FRAMEWORKS", "isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = \(list(files)); runOnlyForDeploymentPostprocessing = 0; ")
            add("\(target)_SOURCES", "isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0; ")
            add("\(target)_CONFIGURATIONS", "isa = XCConfigurationList; buildConfigurations = \(list([id("\(target)_DEBUG"), id("\(target)_RELEASE")])); "
                + "defaultConfigurationIsVisible = 0; defaultConfigurationName = Release; ")
        }
        add("APP_EMBED", "isa = PBXCopyFilesBuildPhase; buildActionMask = 2147483647; dstPath = \"\"; dstSubfolderSpec = 10; "
            + "files = \(list(frameworks.map { id("APP_EMBED_\($0.index)") })); name = \"Embed Frameworks\"; runOnlyForDeploymentPostprocessing = 0; ")
        for folder in ["App", "Stories", "Tests"] {
            add("FOLDER_\(folder)", "isa = PBXFileSystemSynchronizedRootGroup; path = \(folder); sourceTree = \"<group>\"; ")
        }
        add("APP_FILE", "isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = \(quote(t.product + ".app")); sourceTree = BUILT_PRODUCTS_DIR; ")
        add("TESTS_FILE", "isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = \(quote(t.storiesModule + "Tests.xctest")); sourceTree = BUILT_PRODUCTS_DIR; ")
        add("PRODUCTS", "isa = PBXGroup; children = \(list([id("APP_FILE"), id("TESTS_FILE")])); name = Products; sourceTree = \"<group>\"; ")
        add("MAIN", "isa = PBXGroup; children = \(list(["App", "Stories", "Tests"].map { id("FOLDER_\($0)") } + projects.indices.map { id("PROJECT_FILE_\($0)") } + [id("PRODUCTS")])); sourceTree = \"<group>\"; ")

        func target(_ key: String, name: String, type: String, folders: [String], phases: [String], products: Int) {
            add("\(key)_TARGET", "isa = PBXNativeTarget; buildConfigurationList = \(id("\(key)_CONFIGURATIONS")); buildPhases = \(list(phases.map(id))); buildRules = (); "
                + "dependencies = \(list(frameworks.map { id("\(key)_DEPENDENCY_\($0.index)") })); fileSystemSynchronizedGroups = \(list(folders.map { id("FOLDER_\($0)") })); "
                + "name = \(quote(name)); packageProductDependencies = \(list((0..<products).map { id("\(key)_PRODUCT_\($0)") })); productName = \(quote(name)); "
                + "productReference = \(id("\(key)_FILE")); productType = \"\(type)\"; ")
        }
        target("APP", name: t.product, type: "com.apple.product-type.application", folders: ["App", "Stories"],
               phases: ["APP_SOURCES", "APP_FRAMEWORKS", "APP_EMBED"], products: 1 + products.count)
        // The stories are compiled into the test bundle as well, so the tests need no running app.
        target("TESTS", name: t.storiesModule + "Tests", type: "com.apple.product-type.bundle.unit-test", folders: ["Stories", "Tests"],
               phases: ["TESTS_SOURCES", "TESTS_FRAMEWORKS"], products: 2 + products.count)

        let platform = mac
            ? "SDKROOT = macosx; SUPPORTED_PLATFORMS = macosx; MACOSX_DEPLOYMENT_TARGET = \(quote(t.minimumOS)); LD_RUNPATH_SEARCH_PATHS = (\"$(inherited)\", \"@executable_path/../Frameworks\", \"@loader_path/../Frameworks\", ); "
            : "SDKROOT = iphoneos; SUPPORTED_PLATFORMS = \"iphoneos iphonesimulator\"; TARGETED_DEVICE_FAMILY = \"1,2\"; IPHONEOS_DEPLOYMENT_TARGET = \(quote(t.minimumOS)); "
                + "LD_RUNPATH_SEARCH_PATHS = (\"$(inherited)\", \"@executable_path/Frameworks\", \"@loader_path/Frameworks\", ); "
                + "INFOPLIST_KEY_UIApplicationSceneManifest_Generation = YES; INFOPLIST_KEY_UILaunchScreen_Generation = YES; "
        let common = "ALWAYS_SEARCH_USER_PATHS = NO; CODE_SIGN_IDENTITY = \"-\"; CODE_SIGN_STYLE = Manual; CURRENT_PROJECT_VERSION = 1; ENABLE_USER_SCRIPT_SANDBOXING = YES; "
            + "GENERATE_INFOPLIST_FILE = YES; MARKETING_VERSION = 1.0; PRODUCT_NAME = \"$(TARGET_NAME)\"; SWIFT_VERSION = 6.0; " + platform
        let debug = "DEBUG_INFORMATION_FORMAT = dwarf; ENABLE_TESTABILITY = YES; ONLY_ACTIVE_ARCH = YES; SWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG; SWIFT_OPTIMIZATION_LEVEL = \"-Onone\"; "
        let release = "DEBUG_INFORMATION_FORMAT = \"dwarf-with-dsym\"; ONLY_ACTIVE_ARCH = YES; SWIFT_COMPILATION_MODE = wholemodule; SWIFT_OPTIMIZATION_LEVEL = \"-O\"; "
        func configuration(_ key: String, _ name: String, _ settings: String) {
            add("\(key)_\(name.uppercased())", "isa = XCBuildConfiguration; buildSettings = {\(settings)}; name = \(name); ")
        }
        for (name, settings) in [("Debug", debug), ("Release", release)] {
            configuration("PROJECT", name, common + settings)
            configuration("APP", name, "PRODUCT_BUNDLE_IDENTIFIER = \(quote(t.bundleId)); ")
            configuration("TESTS", name, "PRODUCT_BUNDLE_IDENTIFIER = \(quote(t.bundleId + ".tests")); ")
        }
        add("PROJECT_CONFIGURATIONS", "isa = XCConfigurationList; buildConfigurations = \(list([id("PROJECT_DEBUG"), id("PROJECT_RELEASE")])); "
            + "defaultConfigurationIsVisible = 0; defaultConfigurationName = Release; ")
        let references = projects.indices.map { "{ProductGroup = \(id("PRODUCTS_OF_\($0)")); ProjectRef = \(id("PROJECT_FILE_\($0)")); }" }
        add("PROJECT", "isa = PBXProject; attributes = {BuildIndependentTargetsInParallel = 1; }; buildConfigurationList = \(id("PROJECT_CONFIGURATIONS")); "
            + "developmentRegion = en; hasScannedForEncodings = 0; knownRegions = (en, Base, ); mainGroup = \(id("MAIN")); "
            + "packageReferences = \(list(packages.indices.map { id("PACKAGE_\($0)") })); preferredProjectObjectVersion = 77; productRefGroup = \(id("PRODUCTS")); "
            + "projectDirPath = \"\"; projectReferences = \(list(references)); projectRoot = \"\"; targets = \(list([id("APP_TARGET"), id("TESTS_TARGET")])); ")

        return """
        // !$*UTF8*$!
        {
        \tarchiveVersion = 1;
        \tclasses = {};
        \tobjectVersion = 77;
        \tobjects = {
        \(objects.sorted().joined(separator: "\n"))
        \t};
        \trootObject = \(id("PROJECT"));
        }

        """
    }

    var scheme: String {
        func reference(_ key: String, _ name: String, _ file: String) -> String {
            """
            <BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "UILENS_\(key)" BuildableName = "\(file)" BlueprintName = "\(name)" ReferencedContainer = "container:\(template.product).xcodeproj"/>
            """
        }
        let app = reference("APP_TARGET", template.product, template.product + ".app")
        let tests = reference("TESTS_TARGET", template.storiesModule + "Tests", template.storiesModule + "Tests.xctest")
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <Scheme version = "1.7">
           <BuildAction parallelizeBuildables = "YES" buildImplicitDependencies = "YES">
              <BuildActionEntries>
                 <BuildActionEntry buildForTesting = "YES" buildForRunning = "YES" buildForProfiling = "YES" buildForArchiving = "NO" buildForAnalyzing = "YES">
                    \(app)
                 </BuildActionEntry>
              </BuildActionEntries>
           </BuildAction>
           <TestAction buildConfiguration = "Debug" shouldUseLaunchSchemeArgsEnv = "YES">
              <Testables>
                 <TestableReference skipped = "NO">
                    \(tests)
                 </TestableReference>
              </Testables>
           </TestAction>
           <LaunchAction buildConfiguration = "Debug" launchStyle = "0" useCustomWorkingDirectory = "NO" ignoresPersistentStateOnLaunch = "YES" debugDocumentVersioning = "YES" allowLocationSimulation = "YES">
              <BuildableProductRunnable runnableDebuggingMode = "0">
                 \(app)
              </BuildableProductRunnable>
           </LaunchAction>
        </Scheme>

        """
    }
}
#endif
