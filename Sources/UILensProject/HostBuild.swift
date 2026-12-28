#if os(macOS)
import Foundation
import UILensCore
import UILensProtocol
import UILensWatch

/// Outcome of building only the host target and what it depends on.
public struct HostBuildOutcome: Sendable {
    /// Nil when the build failed; the last good artifact stays with the caller.
    public var artifact: HostArtifact?
    public var result: CommandResult
    public var diagnostics: [ReloadStatus.Diagnostic]
    /// The exact command that ran, for display.
    public var command: String
    /// The build was skipped because the cache key matched and the artifact is still there.
    public var reused: Bool
    /// The build stopped because it may not download packages; see ``HostBuilder/resolves``.
    public var needsDownload = false
    public init(artifact: HostArtifact?, result: CommandResult, diagnostics: [ReloadStatus.Diagnostic], command: String, reused: Bool) {
        (self.artifact, self.result, self.diagnostics, self.command, self.reused) = (artifact, result, diagnostics, command, reused)
    }
}

/// Builds the host of one project. Cancelling the task cancels the build.
public protocol ProjectHostBuilding: Sendable {
    func build(configuration: HostProcess.Configuration, onLine: (@Sendable (String) -> Void)?) async -> HostBuildOutcome
}

/// The builder a project's `uilens.json` asks for. Builds only the host target, in a directory of
/// its own outside the project, and does not start the build system when nothing changed.
public struct HostBuilder: ProjectHostBuilding {
    public let project: Project
    /// Simulator to build for and launch on; only an iOS host needs one.
    public var simulator: String?
    /// Allows downloading packages the project depends on. Without it a build that needs one fails
    /// and names it.
    public var resolves = false
    /// Limits parallel compile jobs.
    public var jobs: Int?
    /// Build products and the cache record. Safe to delete.
    public var buildDirectory: URL
    /// Nil means the SDK of the running program.
    public var sdk: BundledSDK?

    public init(project: Project, simulator: String? = nil) {
        (self.project, self.simulator) = (project, simulator)
        buildDirectory = Self.buildDirectory(of: project.root)
    }

    public static func buildDirectory(of root: URL) -> URL {
        cache.appendingPathComponent(Project.id(for: root))
    }

    /// Everything UILens keeps outside projects while building. Safe to delete.
    static var cache: URL {
        // Where everything else of the desktop goes too, when a test or a script moves it.
        if let state = ProcessInfo.processInfo.environment["UILENS_STATE_DIR"], !state.isEmpty {
            return URL(fileURLWithPath: state).appendingPathComponent("builds")
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/UILens/Projects")
    }

    /// Deletes the build products, so the next build starts from nothing.
    public func clean() throws(ProjectError) {
        guard FileManager.default.fileExists(atPath: buildDirectory.path) else { return }
        do { try FileManager.default.removeItem(at: buildDirectory) } catch { throw ProjectError("Cannot delete \(buildDirectory.path): \(error.localizedDescription)") }
    }

    public func build(configuration: HostProcess.Configuration = .debug, onLine: (@Sendable (String) -> Void)? = nil) async -> HostBuildOutcome {
        var plain: (@Sendable (String) -> Void)?
        if let onLine { plain = { line in onLine(DiagnosticParser.plain(line)) } }
        do throws(ProjectError) {
            var outcome = try await run(configuration, onLine: plain)
            outcome.result.output = DiagnosticParser.plain(outcome.result.output)
            return outcome
        } catch {
            var outcome = HostBuildOutcome(artifact: nil, result: CommandResult(status: 1, output: Task.isCancelled ? "Cancelled" : error.message), diagnostics: [], command: "", reused: false)
            outcome.needsDownload = error.needsDownload
            return outcome
        }
    }

    private func run(_ configuration: HostProcess.Configuration, onLine: (@Sendable (String) -> Void)?) async throws(ProjectError) -> HostBuildOutcome {
        let started = ContinuousClock.now
        let build = try prepare(configuration)
        let toolchain = try await Toolchain.current()
        if case .xcode = project.config.host { try toolchain.requireXcode() }
        let sdkHash = try refreshSDK(onLine)
        let file = buildDirectory.appendingPathComponent("\(build.platform)-\(configuration.rawValue).json")
        let previous = BuildRecord.load(file)
        func inputs(_ packages: [URL]) throws(ProjectError) -> BuildInputs {
            try BuildInputs(project: project, configuration: configuration, toolchain: toolchain.identity, sdk: sdkHash, packages: packages)
        }
        var before = try inputs(previous?.packages ?? [])

        if let previous, previous.inputs == before, previous.isIntact {
            onLine?("Up to date")
            return HostBuildOutcome(artifact: build.artifact(previous.artifact), result: CommandResult(status: 0, output: "Up to date", millis: started.duration(to: .now).milliseconds),
                                    diagnostics: [], command: Self.shell(build.command), reused: true)
        }
        onLine?("Building: " + (previous.map { $0.inputs == before ? "the built host is missing or was changed" : before.changes(since: $0.inputs).joined(separator: ", ") + " changed" } ?? "no earlier build"))
        let (packages, resolving) = try await settlePackages(for: build, retry: "uilens build --resolve", onLine: onLine)
        if let resolving, !resolving.succeeded { return failed(resolving, command: build.resolve) }
        // With the packages just read, and with the Package.resolved that resolving wrote.
        before = try inputs(packages)

        // An unfinished build leaves no record that could vouch for its half-written products.
        try? FileManager.default.removeItem(at: file)
        let result = await Command.run(build.command, onLine: onLine)
        guard result.succeeded else { return failed(result, command: build.command) }
        // Another toolchain may write elsewhere and leave the old host where it was.
        let built = try await build.locate(previous?.inputs.toolchain == toolchain.identity ? previous : nil)
        guard let record = BuildRecord(artifact: built, inputs: before, packages: packages) else {
            throw ProjectError("\(Self.shell(build.command)) succeeded but left no \(built.path)")
        }
        // A file saved while the compiler ran may or may not be in the product: then the next build
        // must not be skipped.
        if try inputs(packages) == before { try record.save(file) }
        return HostBuildOutcome(artifact: build.artifact(built), result: result, diagnostics: [], command: Self.shell(build.command), reused: false)
    }

    private var packageRecord: URL { buildDirectory.appendingPathComponent("packages.json") }

    /// Finds the packages of the host and downloads the remote ones when that is allowed. Otherwise
    /// names those that were not downloaded, or not in the versions that are pinned now.
    /// - Returns: directories the host is built from, and the result of resolving when it ran.
    func settlePackages(for build: Prepared, retry: String, onLine: (@Sendable (String) -> Void)?) async throws(ProjectError) -> (local: [URL], resolving: CommandResult?) {
        let directories = [project.root, build.home], known = PackageRecord.load(packageRecord)
        // Reading the manifests takes seconds, and they rarely change.
        if !resolves, let known, known.manifests == BuildInputs.dependencies(directories + known.local), hasDownloaded(known.remote, for: build) { return (known.local, nil) }
        let found = try await dependencies()
        var resolving: CommandResult?
        if !found.remote.isEmpty, resolves || !hasDownloaded(found.remote, for: build) {
            guard resolves else {
                throw ProjectError("This project depends on packages that are not downloaded yet, or not in the versions it asks for now:\n" + found.remote.map { "  \($0)" }.joined(separator: "\n")
                    + "\nTo download them, run: \(retry)", needsDownload: true)
            }
            let result = await Command.run(build.resolve, onLine: onLine)
            guard result.succeeded else { return (found.local, result) }
            resolving = result
        }
        try PackageRecord(local: found.local, remote: found.remote, manifests: BuildInputs.dependencies(directories + found.local),
                          pins: PackageRecord.pins(found.remote, resolved: build.resolvedFile)).save(packageRecord)
        return (found.local, resolving)
    }

    /// Whether these packages, in the versions pinned now, were downloaded with permission.
    func hasDownloaded(_ remote: [String], for build: Prepared) -> Bool {
        remote.isEmpty || FileManager.default.fileExists(atPath: build.downloads.path)
            && PackageRecord.load(packageRecord)?.pins == PackageRecord.pins(remote, resolved: build.resolvedFile)
    }

    private func failed(_ result: CommandResult, command: [String]) -> HostBuildOutcome {
        var result = result, needsDownload = false
        if Task.isCancelled { result.output += "\nCancelled" }
        else if result.output.contains("a resolved file is required") || result.output.contains("out-of-date resolved file") || result.output.contains("-onlyUsePackageVersionsFromResolvedFile") {
            needsDownload = true
            result.output += "\nerror: the packages this project depends on changed. To download them, run: uilens build --resolve"
        }
        var outcome = HostBuildOutcome(artifact: nil, result: result, diagnostics: DiagnosticParser.errors(in: result.output), command: Self.shell(command), reused: false)
        outcome.needsDownload = needsDownload
        return outcome
    }

    // MARK: What to run

    var scratch: URL { buildDirectory.appendingPathComponent("build") }
    var derivedData: URL { buildDirectory.appendingPathComponent("DerivedData") }
    /// Neither resolves versions again on its own.
    var packageOptions: [String] { ["--scratch-path", scratch.path, "--disable-automatic-resolution"] + (jobs.map { ["--jobs", "\($0)"] } ?? []) }
    var xcodeOptions: [String] { ["-onlyUsePackageVersionsFromResolvedFile"] + (jobs.map { ["-jobs", "\($0)"] } ?? []) }

    struct Prepared {
        var platform: ApplePlatform
        var command: [String]
        var resolve: [String]
        /// The directory of the package or of the Xcode container.
        var home: URL
        /// The versions the host is built with.
        var resolvedFile: URL
        /// Exists once packages were downloaded.
        var downloads: URL
        var artifact: @Sendable (URL) -> HostArtifact
        var locate: (BuildRecord?) async throws(ProjectError) -> URL
    }

    func prepare(_ configuration: HostProcess.Configuration) throws(ProjectError) -> Prepared {
        switch project.config.host {
        case .swiftPM(let path, let product):
            try Self.check(product, "product")
            let package = try project.resolve(path), scratch = scratch
            guard FileManager.default.fileExists(atPath: package.appendingPathComponent(SwiftPackage.manifest).path) else { throw ProjectError("\(package.path) has no \(SwiftPackage.manifest). Restore it, or run uilens init after deleting \(ProjectConfig.fileName)") }
            var builder = SwiftPMBuilder(package: package, product: product)
            builder.options = packageOptions
            if configuration == .optimized { builder.options += ["--configuration", "release"] }
            let build = builder
            return Prepared(platform: .macOS, command: build.command, resolve: ["xcrun", "swift", "package", "--package-path", package.path, "--scratch-path", scratch.path, "resolve"],
                            home: package, resolvedFile: package.appendingPathComponent("Package.resolved"), downloads: scratch.appendingPathComponent("workspace-state.json"),
                            artifact: { .executable($0) }, locate: { previous throws(ProjectError) in
                // Asking SwiftPM for the directory costs about a second.
                if let known = previous?.artifact, known.lastPathComponent == product { return known }
                do { return try await build.executable() } catch { throw ProjectError("\(error)") }
            })
        case .xcode(let path, let scheme, let platform, let bundleId, let productName):
            try Self.check(scheme, "scheme")
            if let productName { try Self.check(productName, "productName") }
            guard bundleId.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9.-]{0,200}/) != nil else { throw ProjectError("\(ProjectConfig.fileName): \"\(bundleId)\" is not a bundle identifier") }
            let container = try project.resolve(path), derived = derivedData
            guard ["xcodeproj", "xcworkspace"].contains(container.pathExtension), FileManager.default.fileExists(atPath: container.path) else {
                throw ProjectError("\(container.path) is not an Xcode project or workspace")
            }
            let destination: XcodeDestination
            if platform == .macOS { destination = .mac } else {
                guard let simulator, simulator.wholeMatch(of: /[0-9A-Fa-f-]{36}/) != nil else {
                    throw ProjectError("This host runs in the iOS Simulator. Pass --simulator <udid>; xcrun simctl list devices available shows them")
                }
                destination = .simulator(udid: simulator)
            }
            var builder = XcodeBuilder(project: container, scheme: scheme, destination: destination, derivedData: derived)
            builder.configuration = configuration == .optimized ? "Release" : "Debug"
            builder.options = xcodeOptions
            let app = builder.app(named: productName), device = simulator ?? ""
            return Prepared(platform: platform, command: builder.command,
                            resolve: ["xcodebuild"] + xcodeContainerArguments(container) + ["-scheme", scheme, "-derivedDataPath", derived.path, "-resolvePackageDependencies"],
                            home: container.deletingLastPathComponent(), resolvedFile: BuildInputs.resolvedFile(of: container),
                            downloads: derived.appendingPathComponent("SourcePackages/workspace-state.json"),
                            artifact: { platform == .macOS ? .macApp($0) : .simulatorApp($0, bundleId: bundleId, device: device) },
                            locate: { _ throws(ProjectError) in app })
        }
    }

    /// Names from `uilens.json` become arguments and file names: neither an option nor a path.
    static func check(_ name: String, _ key: String) throws(ProjectError) {
        guard name.wholeMatch(of: /[^\-\/.][^\/]{0,199}/) != nil, !name.unicodeScalars.contains(where: { $0.value < 0x20 }) else {
            throw ProjectError("\(ProjectConfig.fileName): \"\(name)\" is not a usable \(key)")
        }
    }

    /// The command as it can be pasted into a terminal.
    static func shell(_ arguments: [String]) -> String {
        arguments.map { $0.wholeMatch(of: /[A-Za-z0-9_@%+=:,.\/-]+/) != nil ? $0 : "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }.joined(separator: " ")
    }

    /// The file that decides what the host links.
    private func hostManifest() throws(ProjectError) -> URL {
        switch project.config.host {
        case .swiftPM(let path, _): try project.resolve(path).appendingPathComponent(SwiftPackage.manifest)
        case .xcode(let path, _, _, _, _): try project.resolve(path).appendingPathComponent("project.pbxproj")
        }
    }

    /// Brings the project's copy of the SDK up to date and returns its hash. A host that takes
    /// UILens from elsewhere gets no copy.
    func refreshSDK(_ onLine: (@Sendable (String) -> Void)?) throws(ProjectError) -> String {
        guard let text = try? String(contentsOf: try hostManifest(), encoding: .utf8), text.contains(PreviewTemplate.sdkPath) else { return "none" }
        let current: BundledSDK
        do throws(ProjectError) { if let sdk { current = sdk } else { current = try BundledSDK.locate() } } catch {
            guard let installed = BundledSDK.installed(in: project.root) else { throw error }
            onLine?("\(error.message). Using the copy in \(PreviewTemplate.sdkPath)")
            return installed.sha256
        }
        if try current.install(in: project.root) { onLine?("Copied the UILens \(current.info.version) SDK to \(PreviewTemplate.sdkPath)") }
        return current.info.sha256
    }

    /// Directories the host is built from that nobody watches, without the SDK, and what it downloads.
    func dependencies() async throws(ProjectError) -> (local: [URL], remote: [String]) {
        var projects: [URL] = [], found: (local: [URL], remote: [String])
        switch project.config.host {
        case .swiftPM(let path, _): found = try await SwiftPackage.closure(of: [try project.resolve(path)])
        case .xcode(let path, _, _, _, _): (projects, found.local, found.remote) = try await XcodeProject.closure(of: try project.resolve(path))
        }
        let sdk = Project.realPath(project.root.appendingPathComponent(PreviewTemplate.sdkPath).path)
        let root = Project.realPath(project.root.path) ?? project.root.path
        let packages = found.local.filter { url in !(sdk.map { (Project.realPath(url.path) ?? "").hasPrefix($0) } ?? false) }
        let outside = Set(projects.map { $0.deletingLastPathComponent() }).filter { !((Project.realPath($0.path) ?? $0.path) + "/").hasPrefix(root + "/") }
        return (packages + outside.sorted { $0.path < $1.path }, found.remote)
    }
}

extension Duration {
    var milliseconds: Int { Int(components.seconds * 1000 + components.attoseconds / 1_000_000_000_000_000) }
}
#endif
