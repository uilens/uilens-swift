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

/// The builder a project's `uilens.json` asks for.
public struct HostBuilder: ProjectHostBuilding {
    public let project: Project
    /// Simulator to build for and launch on; only an iOS host needs one.
    public var simulator: String?
    /// Allows downloading packages the project depends on. Without it a build that needs one fails
    /// and names it.
    public var resolves = false
    public init(project: Project, simulator: String? = nil) { (self.project, self.simulator) = (project, simulator) }

    public func build(configuration: HostProcess.Configuration = .debug, onLine: (@Sendable (String) -> Void)? = nil) async -> HostBuildOutcome {
        HostBuildOutcome(artifact: nil, result: CommandResult(status: 1, output: "Not implemented yet (T9.2)"), diagnostics: [], command: "", reused: false)
    }
}
#endif
