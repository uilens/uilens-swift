#if os(macOS)
import Foundation
import UILensCore
import UILensProtocol
import UILensWatch

/// One line of `uilens doctor`.
public struct DoctorCheck: Hashable, Sendable {
    public enum State: Hashable, Sendable {
        case passed, warning, failed
        public var glyph: String { switch self { case .passed: "✓"; case .warning: "!"; case .failed: "✗" } }
    }
    public var title: String
    public var state: State
    public var detail: String
    /// What to do about it.
    public var fix: String?
}

/// Looks at everything a preview host needs. Changes, builds and downloads nothing.
public enum Doctor {
    public static func check(_ root: URL) async -> [DoctorCheck] {
        var checks: [DoctorCheck] = []
        func add(_ title: String, _ state: DoctorCheck.State, _ detail: String, _ fix: String? = nil) { checks.append(DoctorCheck(title: title, state: state, detail: detail, fix: fix)) }

        var toolchain: Toolchain?
        do throws(ProjectError) {
            let found = try await Toolchain.current()
            toolchain = found
            add("Swift", .passed, found.swift)
            if let xcode = found.xcode { add("Xcode", .passed, xcode) } else {
                add("Xcode", .warning, "only the command line tools are selected; Xcode projects and tests need Xcode", "sudo xcode-select -s /Applications/Xcode.app")
            }
        } catch { add("Swift", .failed, error.message) }

        var sdk: BundledSDK?
        do throws(ProjectError) {
            let found = try BundledSDK.locate()
            sdk = found
            add("UILens SDK", .passed, "\(found.info.version), protocol \(found.info.protocol), \(found.directory.path)" + (found.isCheckout ? " (source checkout)" : ""))
        } catch { add("UILens SDK", .failed, error.message) }

        guard FileManager.default.fileExists(atPath: root.appendingPathComponent(ProjectConfig.fileName).path) else {
            add("Project", .failed, "\(root.path) has no \(ProjectConfig.fileName)", "uilens init \(HostBuilder.shell([root.path]))")
            return checks
        }
        do throws(ProjectError) {
            let project = try Project.load(root: root)
            add("Project", .passed, "\(project.config.name), \(project.root.path)")
            let host: String
            switch project.config.host {
            case .swiftPM(let path, let product):
                try HostBuilder.check(product, "product")
                let package = try await SwiftPackage.load(try project.resolve(path))
                guard package.products.contains(where: { $0.name == product && !$0.isLibrary }) else {
                    throw ProjectError("\(package.directory.path) has no executable product \(product). It has: \(package.products.map(\.name).joined(separator: ", "))")
                }
                host = "\(product) in \(path)"
            case .xcode(let path, let scheme, let platform, _, _):
                try toolchain?.requireXcode()
                let container = try project.resolve(path)
                guard FileManager.default.fileExists(atPath: container.path) else { throw ProjectError("\(container.path) does not exist") }
                host = "\(scheme) in \(path), \(platform.rawValue)"
            }
            add("Preview host", .passed, host)
            for path in project.config.watch where !FileManager.default.fileExists(atPath: try project.resolve(path).path) {
                add("Watched directory", .warning, "\(path) does not exist", "Correct \"watch\" in \(ProjectConfig.fileName)")
            }

            if let installed = BundledSDK.installed(in: project.root) {
                let current = sdk.map { $0.info == installed } ?? true
                add("SDK copy", current ? .passed : .warning, current ? installed.version : "\(installed.version) differs from this UILens; the next build replaces it")
            } else { add("SDK copy", .warning, "none yet; the next build makes it") }

            let directory = HostBuilder.buildDirectory(of: project.root)
            // Any simulator: it decides nothing about packages, but an iOS host is not described without one.
            let builder = HostBuilder(project: project, simulator: UUID().uuidString)
            let remote = try await builder.dependencies().remote
            if !remote.isEmpty {
                let ready = builder.hasDownloaded(remote, for: try builder.prepare(.debug))
                add("Dependencies", ready ? .passed : .warning, ready ? "downloaded" : "not downloaded in the versions asked for: \(remote.joined(separator: ", "))", ready ? nil : "uilens build --resolve")
            }
            let records = ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }.compactMap(BuildRecord.load)
            add("Last build", records.isEmpty ? .warning : .passed, records.isEmpty ? "none" : records.map { "\($0.inputs.configuration): \($0.isIntact ? $0.artifact.path : "missing or changed, will be built again")" }.joined(separator: "; "),
                records.isEmpty ? "uilens build" : nil)
        } catch { add("Preview host", .failed, error.message) }
        return checks
    }
}
#endif
