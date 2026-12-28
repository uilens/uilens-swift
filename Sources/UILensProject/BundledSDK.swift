#if os(macOS)
import CryptoKit
import Foundation
import UILensProtocol
import UILensWatch

/// The UILens sources a preview target compiles against, and the copy of them a project uses.
public struct BundledSDK: Hashable, Sendable {
    public struct Info: Hashable, Sendable, Codable {
        public var version: String
        public var `protocol`: String
        public var sha256: String
    }
    /// The SwiftPM package.
    public var directory: URL
    public var info: Info
    /// Built from a source checkout instead of shipped with the desktop.
    public var isCheckout: Bool

    static let infoFile = "sdk.json"
    /// Overrides the location.
    public static let variable = "UILENS_SDK"

    /// - Parameter executable: the running `uilens` or `UILens.app` program.
    public static func locate(environment: [String: String] = ProcessInfo.processInfo.environment,
                              executable: URL? = Bundle.main.executableURL) throws(ProjectError) -> BundledSDK {
        if let path = environment[variable], !path.isEmpty {
            guard let sdk = try at(URL(fileURLWithPath: path)) else { throw ProjectError("\(variable) is \(path), which holds no UILens SDK (no Package.swift with Sources/UILensPreview)") }
            return sdk
        }
        guard let executable = executable?.resolvingSymlinksInPath() else { throw ProjectError("Cannot find the UILens SDK. Set \(variable) to its directory") }
        // UILens.app/Contents/{MacOS,Helpers}/<program> → UILens.app/Contents/Resources/SDK
        let contents = executable.deletingLastPathComponent().deletingLastPathComponent()
        if let sdk = try at(contents.appendingPathComponent("Resources/SDK")) { return sdk }
        var directory = executable.deletingLastPathComponent()
        while directory.path != "/" {
            if let sdk = try at(directory) { return sdk }
            directory.deleteLastPathComponent()
        }
        throw ProjectError("Cannot find the UILens SDK next to \(executable.path). Reinstall UILens.app, or set \(variable) to the SDK directory")
    }

    private static func at(_ directory: URL) throws(ProjectError) -> BundledSDK? {
        let fm = FileManager.default
        for candidate in [directory, directory.appendingPathComponent("UILensSwift")] {
            guard fm.fileExists(atPath: candidate.appendingPathComponent(SwiftPackage.manifest).path),
                  fm.fileExists(atPath: candidate.appendingPathComponent("Sources/UILensPreview").path) else { continue }
            for place in [candidate, directory] {
                if let info = try info(in: place) { return BundledSDK(directory: candidate, info: info, isCheckout: false) }
            }
            return BundledSDK(directory: candidate, info: Info(version: UILensVersion.current, protocol: ProtocolVersion.current.description, sha256: try hash(of: candidate)), isCheckout: true)
        }
        return nil
    }

    private static func info(in directory: URL) throws(ProjectError) -> Info? {
        let file = directory.appendingPathComponent(infoFile)
        guard let data = try? Data(contentsOf: file) else { return nil }
        guard let info = try? JSONDecoder().decode(Info.self, from: data), info.sha256.wholeMatch(of: /[0-9a-f]{64}/) != nil else {
            throw ProjectError("\(file.path) is damaged. Reinstall UILens.app")
        }
        guard info.protocol.split(separator: ".").first.flatMap({ Int($0) }) == ProtocolVersion.current.major else {
            throw ProjectError("The SDK in \(directory.path) speaks protocol \(info.protocol), this UILens \(ProtocolVersion.current). Use the SDK of the same release")
        }
        return info
    }

    /// The parts of a checkout a preview target needs. `Tests` comes along because the manifest
    /// names its targets.
    private static let checkoutItems = ["Package.swift", "Package.resolved", "Sources", "Tests"]

    /// Over names and contents of the files, so a changed checkout refreshes the copies.
    static func hash(of directory: URL) throws(ProjectError) -> String {
        var hasher = SHA256()
        for item in checkoutItems {
            for file in SourceTree.files(in: directory.appendingPathComponent(item)) ?? [] {
                guard let data = try? Data(contentsOf: file) else { throw ProjectError("\(file.path) is not readable") }
                hasher.update(data: Data("\(file.path.dropFirst(directory.path.count))\0\(data.count)\0".utf8))
                hasher.update(data: data)
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: The copy in a project

    /// The copy a project has now.
    static func installed(in root: URL) -> Info? {
        let copy = root.appendingPathComponent(PreviewTemplate.sdkPath)
        guard FileManager.default.fileExists(atPath: copy.appendingPathComponent(SwiftPackage.manifest).path) else { return nil }
        return (try? Data(contentsOf: copy.appendingPathComponent(infoFile))).flatMap { try? JSONDecoder().decode(Info.self, from: $0) }
    }

    /// Copies the SDK into the project unless this one is there already. True when it copied.
    @discardableResult
    public func install(in root: URL) throws(ProjectError) -> Bool {
        guard Self.installed(in: root) != info else { return false }
        // The old copy is deleted below, so a link here could cost files that are not UILens's.
        let target = root.standardizedFileURL.appendingPathComponent(PreviewTemplate.sdkPath)
        guard Project.contained(PreviewTemplate.sdkPath, in: root.standardizedFileURL)?.path == target.path else {
            throw ProjectError("\(PreviewTemplate.sdkPath) passes through a symbolic link; remove that link")
        }
        let fm = FileManager.default
        let parent = target.deletingLastPathComponent()
        // Copied next to the target and moved into place, so an interrupted copy is never used.
        let fresh = parent.appendingPathComponent("incoming-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: fresh) }
        do {
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
            if isCheckout {
                try fm.createDirectory(at: fresh, withIntermediateDirectories: true)
                for item in Self.checkoutItems where fm.fileExists(atPath: directory.appendingPathComponent(item).path) {
                    try fm.copyItem(at: directory.appendingPathComponent(item), to: fresh.appendingPathComponent(item))
                }
            } else {
                try fm.copyItem(at: directory, to: fresh)
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(info).write(to: fresh.appendingPathComponent(Self.infoFile))
            if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
            try fm.moveItem(at: fresh, to: target)
        } catch { throw ProjectError("Cannot copy the UILens SDK to \(target.path): \(error.localizedDescription)") }
        return true
    }
}
#endif
