#if os(macOS)
import Foundation
import UILensCore
import UILensWatch

/// What an `.xcodeproj` declares. Read from the file itself, because `xcodebuild` names neither
/// product types nor packages, and downloads remote packages before it answers.
public struct XcodeProject: Hashable, Sendable {
    public struct Target: Hashable, Sendable {
        /// Object IDs that another project needs to depend on this target.
        public var id: String
        public var productId: String?
        public var name: String
        public var productType: String
        public var productFile: String?
        public var isFramework: Bool { productType.hasPrefix("com.apple.product-type.framework") }
        public var isApplication: Bool { productType.hasPrefix("com.apple.product-type.application") }
    }

    public var url: URL
    public var targets: [Target]
    public var configurations: [String]
    /// Directories of packages used by path.
    public var localPackages: [URL]
    public var remotePackages: [String]
    /// Other projects this one builds from.
    public var projectReferences: [URL]

    var directory: URL { url.deletingLastPathComponent() }

    public static func load(_ url: URL) throws(ProjectError) -> XcodeProject {
        let file = url.appendingPathComponent("project.pbxproj")
        guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize else { throw ProjectError("\(url.path) has no project.pbxproj") }
        guard size <= 256 << 20 else { throw ProjectError("\(file.path) is larger than 256 MB; UILens does not read it") }
        guard let data = try? Data(contentsOf: file), let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let objects = plist["objects"] as? [String: [String: Any]], let rootId = plist["rootObject"] as? String, let project = objects[rootId] else {
            throw ProjectError("\(file.path) is not a readable Xcode project. Open it in Xcode to see what is wrong")
        }
        func strings(_ value: Any?) -> [String] { value as? [String] ?? [] }
        func object(_ id: Any?) -> [String: Any]? { (id as? String).flatMap { objects[$0] } }
        let directory = url.deletingLastPathComponent()
        func located(_ reference: [String: Any]) -> URL? {
            (reference["path"] as? String).map { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : directory.appendingPathComponent($0).standardizedFileURL }
        }

        let targets = strings(project["targets"]).compactMap { id -> Target? in
            guard let target = objects[id], let name = target["name"] as? String else { return nil }
            let product = target["productReference"] as? String
            return Target(id: id, productId: product, name: name, productType: target["productType"] as? String ?? "",
                          productFile: object(product)?["path"] as? String)
        }
        let configurations = strings(object(project["buildConfigurationList"])?["buildConfigurations"]).compactMap { objects[$0]?["name"] as? String }
        var local: [URL] = [], remote: [String] = []
        for reference in strings(project["packageReferences"]).compactMap({ objects[$0] }) {
            if let path = reference["relativePath"] as? String { local.append(directory.appendingPathComponent(path).standardizedFileURL) }
            if let address = reference["repositoryURL"] as? String { remote.append(address) }
        }
        // Before Xcode 15 a local package was an ordinary folder reference.
        for reference in objects.values where reference["isa"] as? String == "PBXFileReference" {
            guard let folder = located(reference), FileManager.default.fileExists(atPath: folder.appendingPathComponent(SwiftPackage.manifest).path) else { continue }
            if !local.contains(folder) { local.append(folder) }
        }
        let references = (project["projectReferences"] as? [[String: Any]] ?? []).compactMap { object($0["ProjectRef"]).flatMap(located) }
        return XcodeProject(url: url, targets: targets, configurations: configurations, localPackages: local.sorted { $0.path < $1.path },
                            remotePackages: remote.sorted(), projectReferences: references)
    }

    /// The projects and packages an `.xcworkspace` lists.
    static func contents(ofWorkspace url: URL) throws(ProjectError) -> (projects: [URL], packages: [URL]) {
        let file = url.appendingPathComponent("contents.xcworkspacedata")
        guard let data = try? Data(contentsOf: file) else { throw ProjectError("\(url.path) has no contents.xcworkspacedata") }
        let reader = WorkspaceReader(directory: url.deletingLastPathComponent())
        let parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse() else { throw ProjectError("\(file.path) is not readable: \(parser.parserError.map { "\($0)" } ?? "not XML")") }
        return (reader.found.filter { $0.pathExtension == "xcodeproj" },
                reader.found.filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent(SwiftPackage.manifest).path) })
    }

    /// Every project and every package used by path from `container`, wherever they are, and what
    /// `xcodebuild` would download for them.
    static func closure(of container: URL) async throws(ProjectError) -> (projects: [URL], local: [URL], remote: [String]) {
        var pending = [container], seen: Set<String> = [], projects: [URL] = [], packages: [URL] = [], remote: Set<String> = []
        while let url = pending.popLast() {
            guard seen.insert(url.path).inserted, FileManager.default.fileExists(atPath: url.path) else { continue }
            if url.pathExtension == "xcworkspace" {
                let contents = try contents(ofWorkspace: url)
                pending += contents.projects; packages += contents.packages
            } else {
                let loaded = try load(url)
                projects.append(url)
                pending += loaded.projectReferences; packages += loaded.localPackages; remote.formUnion(loaded.remotePackages)
            }
        }
        let closure = try await SwiftPackage.closure(of: packages)
        return (projects, closure.local, remote.union(closure.remote).sorted())
    }

    /// The build settings of a target, as `xcodebuild` evaluates them.
    func settings(of target: Target, options: [String]) async throws(ProjectError) -> [String: String] {
        let result = await Command.run(["xcodebuild", "-project", url.path, "-target", target.name] + options + ["-showBuildSettings", "-json"])
        struct Entry: Decodable { var target: String; var buildSettings: [String: String] }
        guard result.succeeded, let start = result.output.range(of: "[\n")?.lowerBound, let end = result.output.range(of: "\n]", options: .backwards)?.upperBound,
              let entries = try? JSONDecoder().decode([Entry].self, from: Data(result.output[start..<end].utf8)),
              let entry = entries.first(where: { $0.target == target.name }) else {
            throw ProjectError("xcodebuild cannot read the build settings of \(target.name) in \(url.path):\n\(DiagnosticParser.summary(of: result.output))")
        }
        return entry.buildSettings
    }

    /// Schemes, as `xcodebuild` finds them.
    static func schemes(of container: URL, options: [String]) async throws(ProjectError) -> [String] {
        let result = await Command.run(["xcodebuild"] + xcodeContainerArguments(container) + options + ["-list", "-json"])
        struct Listed: Decodable {
            struct Container: Decodable { var schemes: [String]? }
            var project: Container?
            var workspace: Container?
        }
        guard result.succeeded, let start = result.output.range(of: "{\n")?.lowerBound, let end = result.output.range(of: "\n}", options: .backwards)?.upperBound,
              let listed = try? JSONDecoder().decode(Listed.self, from: Data(result.output[start..<end].utf8)) else {
            throw ProjectError("xcodebuild cannot open \(container.path):\n\(DiagnosticParser.summary(of: result.output))")
        }
        return (listed.workspace ?? listed.project)?.schemes ?? []
    }
}

private final class WorkspaceReader: NSObject, XMLParserDelegate {
    private var groups: [URL]
    private let container: URL
    var found: [URL] = []

    init(directory: URL) { (container, groups) = (directory, [directory]) }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        let parts = (attributes["location"] ?? "group:").split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let path = parts.count == 2 ? parts[1] : ""
        let url: URL = switch parts[0] {
        case "absolute": URL(fileURLWithPath: path)
        case "container": container.appendingPathComponent(path)
        default: (groups.last ?? container).appendingPathComponent(path)
        }
        if name == "Group" { groups.append(url) }
        if name == "FileRef" { found.append(url.standardizedFileURL) }
    }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "Group" { groups.removeLast() }
    }
}
#endif
