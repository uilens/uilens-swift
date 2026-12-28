#if os(macOS)
import Foundation
import Observation
import UILensCore
import UILensProtocol
import UILensWatch

/// `uilens init` and `uilens build` one step at a time, for a window. Every write and every
/// download waits for its own call.
@MainActor
@Observable
public final class OnboardingFlow {
    public enum Phase: Hashable, Sendable {
        case choosing, detecting
        /// Detected; ``plan`` or ``problem`` says what comes next.
        case reviewing
        case applying
        /// `uilens.json` exists: apply is done, or was done before.
        case ready
        case building, built
    }
    public private(set) var phase = Phase.choosing
    public private(set) var root: URL?
    public private(set) var detection: Detection?
    /// What applying would write. Nil until the choices below make one possible.
    public private(set) var plan: OnboardingPlan?
    /// Why the current step does not go on.
    public private(set) var problem: String?
    /// The step that failed would work with ``allowDownloads()``.
    public private(set) var needsDownload = false
    public private(set) var output: [String] = []
    public private(set) var diagnostics: [ReloadStatus.Diagnostic] = []
    public private(set) var command = ""
    public private(set) var project: Project?

    /// IDs of the chosen ``PreviewSource``s.
    public var selection: Set<String> = [] { didSet { if selection != oldValue { replan() } } }
    public var platform: ApplePlatform? { didSet { if platform != oldValue { replan() } } }
    /// Simulator for an iOS host.
    public var simulator = ""

    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var downloads = false
    @ObservationIgnored private let sdk: BundledSDK?
    @ObservationIgnored private let buildDirectory: URL?
    /// Older lines are dropped; the diagnostics keep what matters.
    private static let outputLimit = 400

    /// - Parameters:
    ///   - sdk: nil means the SDK of the running program.
    ///   - buildDirectory: nil means the shared cache.
    public init(sdk: BundledSDK? = nil, buildDirectory: URL? = nil) { (self.sdk, self.buildDirectory) = (sdk, buildDirectory) }

    public var isWorking: Bool { [.detecting, .applying, .building].contains(phase) }
    public var needsSimulator: Bool { if case .xcode(_, _, let platform, _, _)? = project?.config.host { platform != .macOS } else { false } }

    // MARK: Steps

    public func choose(_ url: URL) {
        reset()
        root = url
        detect()
    }

    /// Back to the choice of a folder. Stops what runs.
    public func reset() {
        work?.cancel()
        (phase, root, detection, plan, problem, needsDownload, output, diagnostics, command, project, downloads) = (.choosing, nil, nil, nil, nil, false, [], [], "", nil, false)
        (selection, platform) = ([], nil)
    }

    /// Repeats the step that stopped, this time with permission to download packages.
    public func allowDownloads() {
        guard needsDownload else { return }
        downloads = true
        if project == nil { detect() } else { build() }
    }

    public func apply() {
        guard phase == .reviewing, let plan else { return }
        begin(.applying)
        work = Task {
            // Copies the SDK, some hundred files.
            let result = await Task.detached { Result { () throws(ProjectError) in try plan.apply(); return try Project.load(root: plan.root) } }.value
            guard !Task.isCancelled else { return }
            switch result {
            case .success(let project): (self.project, phase) = (project, .ready)
            case .failure(let error): fail(error, back: .reviewing)
            }
        }
    }

    public func build() {
        guard let project, !isWorking else { return }
        begin(.building)
        (output, diagnostics, command) = ([], [], "")
        var builder = HostBuilder(project: project, simulator: simulator.isEmpty ? nil : simulator)
        builder.resolves = downloads
        builder.sdk = sdk
        if let buildDirectory { builder.buildDirectory = buildDirectory }
        let (lines, continuation) = AsyncStream.makeStream(of: String.self, bufferingPolicy: .bufferingNewest(Self.outputLimit))
        work = Task { [builder] in
            // A child task, so that cancelling this one reaches the compiler.
            async let built = Self.run(builder, continuation)
            for await line in lines {
                guard !Task.isCancelled else { break }
                output.append(line)
                if output.count > Self.outputLimit { output.removeFirst(output.count - Self.outputLimit) }
            }
            let outcome = await built
            guard !Task.isCancelled else { return }
            (diagnostics, command, needsDownload) = (outcome.diagnostics, outcome.command, outcome.needsDownload)
            if outcome.artifact != nil { phase = .built } else {
                problem = outcome.command.isEmpty ? outcome.result.output : outcome.diagnostics.isEmpty ? DiagnosticParser.summary(of: outcome.result.output) : "The preview host was not built."
                phase = .ready
            }
        }
    }

    public func cancelBuild() {
        guard phase == .building else { return }
        work?.cancel()
        (phase, problem) = (.ready, "The build was cancelled.")
    }

    // MARK: Inside

    private nonisolated static func run(_ builder: HostBuilder, _ lines: AsyncStream<String>.Continuation) async -> HostBuildOutcome {
        defer { lines.finish() }
        return await builder.build { lines.yield($0) }
    }

    private func begin(_ phase: Phase) { (self.phase, problem, needsDownload) = (phase, nil, false) }

    private func fail(_ error: ProjectError, back phase: Phase) { (problem, needsDownload, self.phase) = (error.message, error.needsDownload, phase) }

    private func detect() {
        guard let root else { return }
        begin(.detecting)
        let downloads = downloads
        work = Task {
            do throws(ProjectError) {
                if FileManager.default.fileExists(atPath: root.appendingPathComponent(ProjectConfig.fileName).path) {
                    project = try Project.load(root: root)
                    phase = .ready
                    return
                }
                let found = try await ProjectDetector(root: root, allowsDownloads: downloads).detect()
                guard !Task.isCancelled else { return }
                (detection, phase) = (found, .reviewing)
                if found.sources.count == 1 { selection = [found.sources[0].id] } else { replan() }
            } catch {
                if !Task.isCancelled { fail(error, back: .reviewing) }
            }
        }
    }

    private func replan() {
        guard phase == .reviewing, let detection else { return }
        (plan, problem) = (nil, nil)
        // Nothing chosen is a question to the person, not an error; nothing to choose is one.
        guard !selection.isEmpty || detection.sources.isEmpty else { return }
        do throws(ProjectError) {
            let bundled: BundledSDK
            if let sdk { bundled = sdk } else { bundled = try .locate() }
            plan = try .make(for: detection, targets: detection.sources.map(\.id).filter(selection.contains), platform: platform, sdk: bundled)
        } catch { problem = error.message }
    }
}
#endif
