#if os(macOS)
import Foundation
import UILensCore
import UILensProtocol

/// Everything that decides what a host build produces. Two equal values mean that building again
/// would give the same host.
struct BuildInputs: Hashable, Codable {
    var target: String
    var configuration: String
    var toolchain: String
    var protocolVersion: String
    var sdk: String
    /// Manifests, resolved versions and project files, by content.
    var dependencies: String
    /// Every other file, by size and modification time.
    var sources: String

    /// - Parameter packages: packages the last build used by path, wherever they are.
    init(project: Project, configuration: HostProcess.Configuration, toolchain: String, sdk: String, packages: [URL],
         protocolVersion: ProtocolVersion = .current) throws(ProjectError) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        // The platform is part of the target.
        do { target = String(decoding: try encoder.encode(project.config.host), as: UTF8.self) } catch { throw ProjectError("\(error)") }
        (self.configuration, self.toolchain, self.sdk) = (configuration.rawValue, toolchain, sdk)
        self.protocolVersion = protocolVersion.description

        let host: URL = switch project.config.host {
        case .swiftPM(let path, _): try project.resolve(path)
        case .xcode(let path, _, _, _, _): try project.resolve(path).deletingLastPathComponent()
        }
        var watched: [URL] = []
        for path in project.config.watch { watched.append(try project.resolve(path)) }
        dependencies = Self.dependencies([project.root, host] + packages)
        // The preview directory lies in the project; a package used by path may lie anywhere, and
        // nobody watches it, so it counts as a whole. Unlimited trees never match anything.
        sources = SourceTree.fingerprint(watched + [host] + packages) ?? UUID().uuidString
    }

    /// Everything in these directories that decides which packages a build uses, and their versions.
    static func dependencies(_ directories: [URL]) -> String {
        SourceTree.contentHash(directories.flatMap { directory in
            ["Package.swift", "Package.resolved"].map { directory.appendingPathComponent($0) }
                + ProjectDetector.containers(in: directory).flatMap { [$0.appendingPathComponent("project.pbxproj"), $0.appendingPathComponent("contents.xcworkspacedata"), resolvedFile(of: $0)] }
        })
    }

    /// Where Xcode keeps the versions of a project's or a workspace's packages.
    static func resolvedFile(of container: URL) -> URL {
        (container.pathExtension == "xcworkspace" ? container : container.appendingPathComponent("project.xcworkspace")).appendingPathComponent("xcshareddata/swiftpm/Package.resolved")
    }

    /// What to tell a person who wonders why it builds.
    func changes(since other: BuildInputs) -> [String] {
        let pairs: [(String, KeyPath<BuildInputs, String>)] = [("the host target", \.target), ("the configuration", \.configuration), ("the toolchain", \.toolchain), ("the protocol", \.protocolVersion),
                                                               ("the UILens SDK", \.sdk), ("dependencies", \.dependencies), ("sources", \.sources)]
        return pairs.filter { self[keyPath: $0.1] != other[keyPath: $0.1] }.map(\.0)
    }
}

/// The packages of a host as they were when they were last read, and which of them the person allowed
/// to download. SwiftPM and Xcode fetch a newly pinned version without asking, even when they may not
/// choose versions, so whether a build needs permission has to be known before it starts.
struct PackageRecord: Codable {
    /// Directories a host is built from: packages used by path, and projects outside the project.
    var local: [URL]
    var remote: [String]
    /// The manifests all of this was read from; see ``BuildInputs/dependencies(_:)``.
    var manifests: String
    /// The remote packages and their versions.
    var pins: String

    static func pins(_ remote: [String], resolved: URL) -> String { SourceTree.contentHash([resolved]) + " " + remote.joined(separator: " ") }

    static func load(_ file: URL) -> PackageRecord? { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } }

    func save(_ file: URL) throws(ProjectError) {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(self).write(to: file, options: .atomic)
        } catch { throw ProjectError("Cannot write \(file.path): \(error.localizedDescription)") }
    }
}

/// The last successful build of one configuration.
struct BuildRecord: Codable {
    var artifact: URL
    var inputs: BuildInputs
    var packages: [URL]
    /// Size and modification time of the program, so a deleted or replaced one is noticed.
    var stamp: String

    init?(artifact: URL, inputs: BuildInputs, packages: [URL]) {
        guard let stamp = Self.stamp(of: artifact) else { return nil }
        (self.artifact, self.inputs, self.packages, self.stamp) = (artifact, inputs, packages, stamp)
    }

    var isIntact: Bool { Self.stamp(of: artifact) == stamp }

    static func stamp(of artifact: URL) -> String? {
        var program = artifact
        if artifact.pathExtension == "app" {
            let mac = artifact.appendingPathComponent("Contents/Info.plist"), ios = artifact.appendingPathComponent("Info.plist")
            for (plist, directory) in [(mac, artifact.appendingPathComponent("Contents/MacOS")), (ios, artifact)] {
                if let name = NSDictionary(contentsOf: plist)?["CFBundleExecutable"] as? String { program = directory.appendingPathComponent(name); break }
            }
        }
        var info = stat()
        guard stat(program.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        return "\(info.st_size) \(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)"
    }

    static func load(_ file: URL) -> BuildRecord? { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } }

    func save(_ file: URL) throws(ProjectError) {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(self).write(to: file, options: .atomic)
        } catch { throw ProjectError("Cannot write \(file.path): \(error.localizedDescription)") }
    }
}
#endif
