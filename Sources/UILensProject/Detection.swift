#if os(macOS)
import Foundation
import UILensCore
import UILensWatch

/// Something a preview host can import: a library product of a Swift package or a framework of an
/// Xcode project.
public struct PreviewSource: Hashable, Sendable, Identifiable {
    public enum Origin: Hashable, Sendable {
        case product(SwiftPackage)
        case framework(XcodeProject, XcodeProject.Target)
    }
    /// The product or target name; what `uilens init --target` takes.
    public var name: String
    public var modules: [String]
    public var origin: Origin
    public var platforms: [ApplePlatform]
    /// Declared minimum OS versions.
    public var minimums: [ApplePlatform: String]

    public var id: String {
        switch origin {
        case .product(let package): "\(package.directory.path)#\(name)"
        case .framework(let project, _): "\(project.url.path)#\(name)"
        }
    }
    public var kind: String { if case .product = origin { "library product" } else { "framework target" } }
    var isPackage: Bool { if case .product = origin { true } else { false } }
}

/// What a directory holds, from SwiftPM and Xcode themselves.
public struct Detection: Hashable, Sendable {
    public enum Container: Hashable, Sendable {
        case package(SwiftPackage)
        /// A project or workspace, the projects it consists of, and its schemes.
        case xcode(URL, projects: [XcodeProject], schemes: [String])
    }
    public var root: URL
    public var name: String
    public var toolchain: Toolchain
    public var container: Container
    public var sources: [PreviewSource]
    /// Things worth knowing that stop nothing.
    public var notes: [String]

    /// Directories and module names a new target must not repeat.
    var usedModules: Set<String> {
        switch container {
        case .package(let package): Set(package.targets.map(\.module))
        case .xcode(_, let projects, _): Set(projects.flatMap { $0.targets.map(\.name) }).union(sources.flatMap(\.modules))
        }
    }

    public var summary: [String] {
        var lines: [String] = []
        switch container {
        case .package(let package):
            lines.append("Swift package \(package.name) (tools \(package.toolsVersion))")
            lines.append("Products: \(package.products.map(\.name).joined(separator: ", "))")
            lines.append("Targets: \(package.targets.map { "\($0.name) (\($0.type))" }.joined(separator: ", "))")
            if !package.platforms.isEmpty { lines.append("Platforms: \(package.platforms.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))") }
        case .xcode(let url, let projects, let schemes):
            lines.append("Xcode \(url.pathExtension == "xcworkspace" ? "workspace" : "project") \(url.lastPathComponent)")
            lines.append("Targets: \(projects.flatMap(\.targets).map(\.name).joined(separator: ", "))")
            lines.append("Schemes: \(schemes.joined(separator: ", "))")
        }
        lines.append("Can be previewed: " + (sources.isEmpty ? "nothing" : sources.map { "\($0.name) (\($0.kind); \($0.platforms.map(\.rawValue).joined(separator: ", ")))" }.joined(separator: ", ")))
        lines.append("Toolchain: \(toolchain.swift)" + (toolchain.xcode.map { "; \($0)" } ?? ""))
        return lines
    }
}

public struct ProjectDetector: Sendable {
    public var root: URL
    /// An `.xcodeproj` or `.xcworkspace` in the root, when it holds several or a package as well.
    public var container: String?
    /// `xcodebuild` downloads remote packages before it answers anything, so that needs a yes.
    public var allowsDownloads: Bool

    public init(root: URL, container: String? = nil, allowsDownloads: Bool = false) {
        (self.root, self.container, self.allowsDownloads) = (root.resolvingSymlinksInPath().standardizedFileURL, container, allowsDownloads)
    }

    public func detect() async throws(ProjectError) -> Detection {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw ProjectError("\(root.path) is not a directory")
        }
        let toolchain = try await Toolchain.current()
        let containers = Self.containers(in: root)
        if let container {
            guard let url = Project.contained(container, in: root), ["xcodeproj", "xcworkspace"].contains(url.pathExtension),
                  FileManager.default.fileExists(atPath: url.path) else {
                throw ProjectError("\(container) is not an .xcodeproj or .xcworkspace in \(root.path)")
            }
            return try await xcode(url, toolchain)
        }
        if FileManager.default.fileExists(atPath: root.appendingPathComponent(SwiftPackage.manifest).path) {
            var detection = try await package(toolchain)
            if let first = containers.first {
                detection.notes.append("Used Package.swift. For the Xcode project instead: uilens init --container \(first.lastPathComponent)")
            }
            return detection
        }
        switch containers.count {
        case 0: throw ProjectError(nothingFound())
        case 1: return try await xcode(containers[0], toolchain)
        default:
            // A workspace beside the projects it consists of is the thing people open.
            let workspaces = containers.filter { $0.pathExtension == "xcworkspace" }
            if workspaces.count == 1 {
                let listed = try XcodeProject.contents(ofWorkspace: workspaces[0]).projects.map(\.path)
                if containers.allSatisfy({ $0 == workspaces[0] || listed.contains($0.path) }) { return try await xcode(workspaces[0], toolchain) }
            }
            throw ProjectError("\(root.path) has several Xcode containers. Choose one:\n"
                + containers.map { "  uilens init --container \($0.lastPathComponent)" }.joined(separator: "\n"))
        }
    }

    static func containers(in root: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return names.filter { ["xcodeproj", "xcworkspace"].contains(($0 as NSString).pathExtension) }.sorted().map { root.appendingPathComponent($0) }
    }

    /// Says where a project does exist: people often start one directory too high.
    private func nothingFound() -> String {
        var message = "No Package.swift, .xcodeproj or .xcworkspace in \(root.path)."
        var below: [String] = []
        let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
        var visited = 0
        while let url = walker?.nextObject() as? URL, visited < 20_000, below.count < 10 {
            visited += 1
            if (walker?.level ?? 0) >= 3 { walker?.skipDescendants() }
            if url.lastPathComponent == SwiftPackage.manifest || ["xcodeproj", "xcworkspace"].contains(url.pathExtension) { below.append(url.deletingLastPathComponent().path) }
        }
        let directories = Set(below).sorted()
        if !directories.isEmpty { message += " Found one level or more below; run:\n" + directories.map { "  uilens init \($0)" }.joined(separator: "\n") }
        return message
    }

    private func package(_ toolchain: Toolchain) async throws(ProjectError) -> Detection {
        let package = try await SwiftPackage.load(root)
        var notes: [String] = []
        if !package.remoteDependencies.isEmpty {
            notes.append("The first build downloads \(package.remoteDependencies.joined(separator: ", ")); UILens asks before it does.")
        }
        return Detection(root: root, name: package.name, toolchain: toolchain, container: .package(package), sources: Self.sources(in: package), notes: notes)
    }

    static func sources(in package: SwiftPackage) -> [PreviewSource] {
        let names: [ApplePlatform: String] = [.macOS: "macos", .iOS: "ios"]
        let minimums = names.compactMapValues { package.platforms[$0] }
        // A manifest without platforms supports all of them.
        let platforms = package.platforms.isEmpty ? [.macOS, .iOS] : minimums.keys.sorted()
        return package.products.filter(\.isLibrary).map { product in
            PreviewSource(name: product.name, modules: product.targets.compactMap { name in package.targets.first { $0.name == name && $0.type != "test" }?.module },
                          origin: .product(package), platforms: platforms, minimums: minimums)
        }
    }

    private func xcode(_ url: URL, _ toolchain: Toolchain) async throws(ProjectError) -> Detection {
        try toolchain.requireXcode()
        var notes: [String] = [], projectURLs = [url], packages: [URL] = []
        if url.pathExtension == "xcworkspace" { (projectURLs, packages) = try XcodeProject.contents(ofWorkspace: url) }
        var projects: [XcodeProject] = []
        for candidate in projectURLs {
            guard isInside(candidate) else { notes.append("\(candidate.path) is outside \(root.path) and was not read"); continue }
            projects.append(try XcodeProject.load(candidate))
        }
        packages += projects.flatMap(\.localPackages)
        // Of everything Xcode opens with it, also what UILens does not read: xcodebuild resolves it all.
        let remote = try await XcodeProject.closure(of: url).remote
        // Where the host build looks for them, so nothing is downloaded twice.
        let clones = HostBuilder.buildDirectory(of: root).appendingPathComponent("DerivedData/SourcePackages")
        guard remote.isEmpty || allowsDownloads else {
            throw ProjectError("\(url.lastPathComponent) uses packages that xcodebuild downloads before it answers anything:\n"
                + remote.map { "  \($0)" }.joined(separator: "\n") + "\nTo allow that, run: uilens init --resolve", needsDownload: true)
        }
        let options = ["-clonedSourcePackagesDirPath", clones.path]
        let schemes = try await XcodeProject.schemes(of: url, options: options)

        var sources: [PreviewSource] = []
        for project in projects {
            for target in project.targets where target.isFramework {
                let settings = try await project.settings(of: target, options: options)
                let supported = Set((settings["SUPPORTED_PLATFORMS"] ?? "").split(separator: " "))
                let platforms = [ApplePlatform.macOS, .iOS].filter { supported.contains($0 == .macOS ? "macosx" : "iphonesimulator") }
                var minimums: [ApplePlatform: String] = [:]
                if platforms.contains(.macOS) { minimums[.macOS] = settings["MACOSX_DEPLOYMENT_TARGET"] }
                if platforms.contains(.iOS) { minimums[.iOS] = settings["IPHONEOS_DEPLOYMENT_TARGET"] }
                sources.append(PreviewSource(name: target.name, modules: [settings["PRODUCT_MODULE_NAME"] ?? target.name], origin: .framework(project, target),
                                             platforms: platforms, minimums: minimums))
            }
        }
        var seen: Set<String> = []
        for directory in packages where seen.insert(directory.path).inserted {
            guard isInside(directory) else { notes.append("The package \(directory.path) is outside \(root.path) and was not read"); continue }
            sources += Self.sources(in: try await SwiftPackage.load(directory))
        }
        let apps = projects.flatMap(\.targets).filter(\.isApplication).map(\.name)
        if !apps.isEmpty {
            notes.append("Views in the sources of an app target (\(apps.joined(separator: ", "))) cannot be previewed: another program can import a framework or a package, not an app.")
        }
        return Detection(root: root, name: url.deletingPathExtension().lastPathComponent, toolchain: toolchain,
                         container: .xcode(url, projects: projects, schemes: schemes), sources: sources, notes: notes)
    }

    private func isInside(_ url: URL) -> Bool {
        guard let base = Project.realPath(root.path), let real = Project.realPath(url.path) else { return false }
        return real == base || real.hasPrefix(base + "/")
    }
}
#endif
