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
        let url = root.appendingPathComponent(path).resolvingSymlinksInPath().standardizedFileURL
        guard !path.hasPrefix("/"), url.path == root.path || url.path.hasPrefix(root.path + "/") else {
            throw ProjectError("\(ProjectConfig.fileName): \"\(path)\" is outside the project")
        }
        return url
    }
}

public struct ProjectError: Error, Hashable, Sendable, CustomStringConvertible {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}
