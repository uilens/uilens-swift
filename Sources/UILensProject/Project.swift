import CryptoKit
import Foundation

/// A project directory with a readable `uilens.json`.
public struct Project: Hashable, Sendable, Identifiable {
    public let root: URL
    public let config: ProjectConfig
    /// Stable for a directory, and tells nothing about it: names the project's state and build
    /// directories outside the project.
    public var id: String { Self.id(for: root) }

    public init(root: URL, config: ProjectConfig) { (self.root, self.config) = (root.resolvingSymlinksInPath().standardizedFileURL, config) }

    public static func id(for root: URL) -> String {
        let path = root.resolvingSymlinksInPath().standardizedFileURL.path
        return SHA256.hash(data: Data(path.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    public static func load(root: URL) throws(ProjectError) -> Project {
        let file = root.appendingPathComponent(ProjectConfig.fileName)
        guard let data = try? Data(contentsOf: file) else { throw ProjectError("\(root.path) has no \(ProjectConfig.fileName). Run: uilens init \(root.path)") }
        do {
            let config = try JSONDecoder().decode(ProjectConfig.self, from: data)
            guard config.schemaVersion == ProjectConfig.schemaVersion else {
                throw ProjectError("\(file.path) has schemaVersion \(config.schemaVersion); this UILens reads \(ProjectConfig.schemaVersion)")
            }
            return Project(root: root, config: config)
        } catch let error as ProjectError { throw error } catch { throw ProjectError("\(file.path) is not readable: \(error)") }
    }

    /// Resolves a path from the config. A cloned project is untrusted: its file may not point UILens
    /// at directories outside the project.
    public func resolve(_ path: String) throws(ProjectError) -> URL {
        guard let url = Self.contained(path, in: root) else {
            throw ProjectError("\(ProjectConfig.fileName): \"\(path)\" is outside the project")
        }
        return url
    }

    /// `path` below `root`, or nil when it leaves it. Follows the links of the part that exists:
    /// `resolvingSymlinksInPath` leaves a path alone when its last component does not exist yet, so
    /// a link to another directory would go unnoticed for a file about to be created.
    static func contained(_ path: String, in root: URL) -> URL? {
        let url = root.appendingPathComponent(path).standardizedFileURL
        guard !path.hasPrefix("/"), isInside(url.path, root.standardizedFileURL.path), let base = realPath(root.path) else { return nil }
        var existing = url, missing: [String] = []
        var info = stat()
        while lstat(existing.path, &info) != 0 {
            missing.insert(existing.lastPathComponent, at: 0)
            existing.deleteLastPathComponent()
        }
        // Nil for a link to nowhere: writing through it would create its target.
        guard let real = realPath(existing.path), isInside(real, base) else { return nil }
        let relative = ([String(real.dropFirst(base.count))] + missing).joined(separator: "/")
        return root.appendingPathComponent(relative).standardizedFileURL
    }

    private static func isInside(_ path: String, _ root: String) -> Bool { path == root || path.hasPrefix(root.hasSuffix("/") ? root : root + "/") }

    static func realPath(_ path: String) -> String? {
        guard let real = realpath(path, nil) else { return nil }
        defer { free(real) }
        return String(cString: real)
    }
}

public struct ProjectError: Error, Hashable, Sendable, CustomStringConvertible {
    public let message: String
    /// The same call would work once the person allows downloading packages.
    public let needsDownload: Bool
    public init(_ message: String, needsDownload: Bool = false) { (self.message, self.needsDownload) = (message, needsDownload) }
    public var description: String { message }
}
