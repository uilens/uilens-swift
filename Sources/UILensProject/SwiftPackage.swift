#if os(macOS)
import Foundation
import UILensCore
import UILensWatch

/// What SwiftPM says about a package. Reading it resolves nothing and writes nothing into the
/// package.
public struct SwiftPackage: Hashable, Sendable {
    public struct Product: Hashable, Sendable {
        public var name: String
        public var isLibrary: Bool
        public var targets: [String]
    }
    public struct Target: Hashable, Sendable {
        public var name: String
        /// The name to import.
        public var module: String
        public var type: String
        /// Relative to the package.
        public var path: String
        public var dependencies: [String]
    }

    public var directory: URL
    public var name: String
    /// Minimum versions the manifest declares, such as `["macos": "14.0"]`.
    public var platforms: [String: String]
    public var products: [Product]
    public var targets: [Target]
    /// Packages used by path.
    public var localDependencies: [URL]
    /// Packages SwiftPM would download.
    public var remoteDependencies: [String]
    public var toolsVersion: String

    public static let manifest = "Package.swift"

    public static func load(_ directory: URL) async throws(ProjectError) -> SwiftPackage {
        guard FileManager.default.fileExists(atPath: directory.appendingPathComponent(manifest).path) else {
            throw ProjectError("\(directory.path) has no \(manifest)")
        }
        // Without a scratch directory of its own SwiftPM would create .build in the package. Always the
        // same one, because SwiftPM leaves a lock file behind for every name.
        let scratch = HostBuilder.cache.appendingPathComponent("manifests/\(Project.id(for: directory))")
        let result = await Command.run(["xcrun", "swift", "package", "--package-path", directory.path, "--scratch-path", scratch.path,
                                        "--disable-automatic-resolution", "describe", "--type", "json"])
        guard result.succeeded else {
            let located = DiagnosticParser.errors(in: result.output).map { "\($0.file):\($0.line): \($0.message)" }
            let detail = located.isEmpty ? DiagnosticParser.summary(of: result.output) : located.joined(separator: "\n")
            throw ProjectError("SwiftPM cannot read \(directory.appendingPathComponent(manifest).path):\n\(detail)")
        }
        // Warnings share the stream with the JSON and come before it.
        guard let start = result.output.range(of: "{\n") else { throw ProjectError("swift package describe printed no description of \(directory.path)") }
        return try decode(Data(result.output[start.lowerBound...].utf8), directory: directory)
    }

    static func decode(_ data: Data, directory: URL) throws(ProjectError) -> SwiftPackage {
        let described: Described
        do { described = try JSONDecoder().decode(Described.self, from: data) } catch {
            throw ProjectError("This SwiftPM describes \(directory.path) in a form UILens does not know: \(error)")
        }
        return SwiftPackage(
            directory: directory, name: described.name,
            platforms: Dictionary((described.platforms ?? []).map { ($0.name, $0.version) }, uniquingKeysWith: { $1 }),
            products: described.products.map { Product(name: $0.name, isLibrary: $0.type.keys.contains("library"), targets: $0.targets) },
            targets: described.targets.map { Target(name: $0.name, module: $0.c99name, type: $0.type, path: $0.path, dependencies: $0.target_dependencies ?? []) },
            localDependencies: described.dependencies.compactMap { $0.path.map { URL(fileURLWithPath: $0) } },
            remoteDependencies: described.dependencies.filter { $0.path == nil }.map { $0.url ?? $0.identity },
            toolsVersion: described.tools_version)
    }

    private struct Described: Decodable {
        struct Platform: Decodable { var name: String; var version: String }
        struct Product: Decodable { var name: String; var targets: [String]; var type: [String: Ignored?] }
        struct Target: Decodable { var name: String; var c99name: String; var type: String; var path: String; var target_dependencies: [String]? }
        struct Dependency: Decodable { var identity: String; var path: String?; var url: String? }
        /// `{"library": ["automatic"]}` or `{"executable": null}`: only the key matters.
        struct Ignored: Decodable { init(from decoder: any Decoder) throws {} }
        var name: String
        var platforms: [Platform]?
        var products: [Product]
        var targets: [Target]
        var dependencies: [Dependency]
        var tools_version: String
    }

    /// Directories whose files the product is built from.
    func sourceDirectories(of product: String) -> [String] {
        var pending = products.first { $0.name == product }?.targets ?? [], seen: Set<String> = [], paths: Set<String> = []
        while let name = pending.popLast() {
            guard seen.insert(name).inserted, let target = targets.first(where: { $0.name == name }) else { continue }
            paths.insert(target.path)
            pending += target.dependencies
        }
        return paths.sorted()
    }

    /// Every package used by path from `directories`, themselves included, and what the whole set
    /// would download.
    static func closure(of directories: [URL]) async throws(ProjectError) -> (local: [URL], remote: [String]) {
        var pending = directories, local: [String: URL] = [:], remote: Set<String> = []
        while !pending.isEmpty {
            // Each description starts SwiftPM once, so one level of the graph is read side by side.
            var level: [URL] = []
            for next in pending where local.updateValue(next, forKey: Project.realPath(next.path) ?? next.path) == nil { level.append(next) }
            guard local.count < 500 else { throw ProjectError("More than 500 local packages; UILens stops here") }
            let read = await withTaskGroup(of: Result<SwiftPackage, ProjectError>.self) { group in
                var waiting = level.makeIterator(), read: [Result<SwiftPackage, ProjectError>] = []
                func start() {
                    guard let next = waiting.next() else { return }
                    group.addTask { do throws(ProjectError) { return .success(try await load(next)) } catch { return .failure(error) } }
                }
                for _ in 0..<4 { start() }
                for await result in group { read.append(result); start() }
                return read
            }
            pending = []
            for result in read {
                let package = try result.get()
                pending += package.localDependencies
                remote.formUnion(package.remoteDependencies)
            }
        }
        return (local.values.sorted { $0.path < $1.path }, remote.sorted())
    }
}
#endif
