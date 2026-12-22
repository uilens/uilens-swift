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
        // An unfinished build leaves no record that could vouch for its half-written products.
        try? FileManager.default.removeItem(at: file)

        // Reading the manifests takes seconds, and they rarely change.
        var packages = previous?.packages ?? []
        if previous?.inputs.dependencies != before.dependencies || !build.isResolved {
            let found = try await dependencies()
            packages = found.local
            if !build.isResolved || resolves, let resolved = try await download(found.remote, for: build, retry: "uilens build --resolve", onLine: onLine) {
                guard resolved.succeeded else { return failed(resolved, command: build.resolve) }
                // Resolving writes Package.resolved, which is one of the inputs.
                before = try inputs(previous?.packages ?? [])
            }
        }

        let result = await Command.run(build.command, onLine: onLine)
        guard result.succeeded else { return failed(result, command: build.command) }
        let built = try await build.locate(previous)
        guard let record = BuildRecord(artifact: built, inputs: try inputs(packages), packages: packages) else {
            throw ProjectError("\(Self.shell(build.command)) succeeded but left no \(built.path)")
        }
        // A file saved while the compiler ran may or may not be in the product: then the next build
        // must not be skipped.
        if try inputs(previous?.packages ?? []) == before { try record.save(file) }
        return HostBuildOutcome(artifact: build.artifact(built), result: result, diagnostics: [], command: Self.shell(build.command), reused: false)
    }

    /// Downloads when that is allowed, and otherwise names what is missing. Nil when nothing is remote.
    func download(_ remote: [String], for build: Prepared, retry: String, onLine: (@Sendable (String) -> Void)?) async throws(ProjectError) -> CommandResult? {
        guard !remote.isEmpty else { return nil }
        guard resolves else {
            throw ProjectError("This project depends on packages that are not downloaded yet:\n" + remote.map { "  \($0)" }.joined(separator: "\n")
                + "\nTo download them, run: \(retry)", needsDownload: true)
        }
        return await Command.run(build.resolve, onLine: onLine)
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
        /// Packages were downloaded here before.
        var isResolved: Bool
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
                            isResolved: FileManager.default.fileExists(atPath: scratch.appendingPathComponent("workspace-state.json").path),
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
                            isResolved: FileManager.default.fileExists(atPath: derived.appendingPathComponent("SourcePackages/workspace-state.json").path),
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

    /// Packages the host uses by path, without the SDK, and what it downloads.
    func dependencies() async throws(ProjectError) -> (local: [URL], remote: [String]) {
        var roots: [URL] = [], remote: [String] = []
        if case .swiftPM(let path, _) = project.config.host { roots = [try project.resolve(path)] }
        else if case .xcode(let path, _, _, _, _) = project.config.host {
            var pending = [try project.resolve(path)], seen: Set<String> = []
            while let url = pending.popLast() {
                guard seen.insert(url.path).inserted, FileManager.default.fileExists(atPath: url.path) else { continue }
                if url.pathExtension == "xcworkspace" {
                    let contents = try XcodeProject.contents(ofWorkspace: url)
                    pending += contents.projects; roots += contents.packages
                } else {
                    let loaded = try XcodeProject.load(url)
                    pending += loaded.projectReferences; roots += loaded.localPackages; remote += loaded.remotePackages
                }
            }
        }
        let closure = try await SwiftPackage.closure(of: roots)
        let sdk = Project.realPath(project.root.appendingPathComponent(PreviewTemplate.sdkPath).path)
        let local = closure.local.filter { url in !(sdk.map { (Project.realPath(url.path) ?? "").hasPrefix($0) } ?? false) }
        return (local, Array(Set(remote + closure.remote)).sorted())
    }
}

extension Duration {
    var milliseconds: Int { Int(components.seconds * 1000 + components.attoseconds / 1_000_000_000_000_000) }
}
#endif
