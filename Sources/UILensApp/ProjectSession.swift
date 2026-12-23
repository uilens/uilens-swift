#if os(macOS)
import AppKit
import Observation
import SwiftUI
import UILensCore
import UILensManager
import UILensProject
import UILensProtocol
import UILensRuntime
import UILensTestProbe
import UILensTransport
import UILensWatch

/// One open project: its host, its builds, and the manager state that outlives both. Two sessions
/// share nothing but the process.
@MainActor
@Observable
final class ProjectSession: Identifiable {
    /// How a session reaches the outside; tests put their own in.
    struct Tools: Sendable {
        /// Asked for every build, so another simulator needs no new session.
        var builder: @Sendable (Project, _ simulator: String?, _ mayDownload: Bool) -> any ProjectHostBuilding = {
            var builder = UILensProject.HostBuilder(project: $0, simulator: $1)
            builder.resolves = $2
            return builder
        }
        var tests: @Sendable (Project, _ simulator: String?, _ mayDownload: Bool) async throws(ProjectError) -> HostTests = { project, simulator, mayDownload throws(ProjectError) in
            var builder = UILensProject.HostBuilder(project: project, simulator: simulator)
            builder.resolves = mayDownload
            // A companion simulator, so that a test run does not quit the preview.
            return try await builder.tests(companion: true)
        }
        /// Asked for every launch: the project moves to other commits, and Xcode gets updated, while
        /// the desktop is open.
        var facts: @Sendable (Project) async -> (toolchain: String?, commit: String?) = { project in
            async let commit = project.revision()
            return (try? await Toolchain.current().swift, await commit)
        }
        var launch: @Sendable (HostArtifact, HostLauncher) async throws(WireFailure) -> any HostChannel = { artifact, launcher throws(WireFailure) in try await launcher.launch(artifact) }
        var debounce = 0.3
    }

    enum HostPhase: Equatable { case none, starting, running, lost }

    /// Crashes that are repaired without asking, within a minute. A story that kills its host does it
    /// again as soon as it is shown, and only a change of code or selection helps then.
    static let freeRestarts = 2
    static let maxStills = 30

    let project: Project
    nonisolated let id: String
    let directory: URL
    /// Nil until a host has sent a catalog for the first time.
    private(set) var manager: ManagerState?
    private(set) var hostPhase = HostPhase.none
    /// What went wrong with the running host, in words for the person.
    private(set) var problem: String?
    private(set) var stills: [StoryId: Still] = [:]
    private(set) var statuses: [StoryId: StoryStatus] = [:]
    /// The last lines of the running build.
    private(set) var buildOutput: [String] = []
    private(set) var isTesting = false
    /// As ``missingPackages``, for the tests: they are built apart from the host.
    private(set) var missingTestPackages: String?
    private(set) var isBuilding = false
    /// The last build was stopped by the person, and nothing has been built since.
    private(set) var isCancelled = false
    /// Why packages have to be downloaded before the host can be built, with their names. Nothing is
    /// downloaded until the person says so.
    private(set) var missingPackages: String?
    @ObservationIgnored private var mayDownload = false
    let reload: ReloadMonitor
    let controller: ReloadController
    var simulator: String? { didSet { if simulator != oldValue { rebuild(replacingRunning: true) } } }
    /// How the host is compiled. Only optimized code says how fast a component is for people.
    var configuration: HostProcess.Configuration { didSet { if configuration != oldValue { rebuild(replacingRunning: true) } } }

    private(set) var channel: (any HostChannel)?
    /// Counts connections. What a host says about itself, such as its pid, does not identify it.
    @ObservationIgnored private var connection = 0

    @ObservationIgnored private let tools: Tools
    @ObservationIgnored private let store: FileStore
    @ObservationIgnored private let preselected: StoryId?
    @ObservationIgnored private var watcher: ReloadWatcher?
    @ObservationIgnored private var events: FileEventSource?
    @ObservationIgnored private var tests: TestServer?
    @ObservationIgnored private var findingTests: Task<Void, Never>?
    @ObservationIgnored private var link: HostLink?
    @ObservationIgnored private var artifact: HostArtifact?
    @ObservationIgnored private var starting: Task<Void, Never>?
    @ObservationIgnored private var isStopped = false
    /// One launch at a time: a crash may ask for one while a build brings another.
    @ObservationIgnored private let launches = BuildGate()
    @ObservationIgnored private var restarts: [ContinuousClock.Instant] = []

    init(project: Project, stateRoot: URL, select: StoryId? = nil, simulator: String? = nil,
         configuration: HostProcess.Configuration = .debug, tools: Tools = Tools()) {
        (self.project, id, self.tools, preselected, self.simulator, self.configuration) = (project, project.id, tools, select, simulator, configuration)
        directory = stateRoot.appendingPathComponent("projects/\(project.id)")
        store = FileStore(url: directory.appendingPathComponent(ReloadFiles.snapshot))
        // Both describe the session before this one.
        for stale in [ReloadFiles.status, "\(TestFiles.folder)/\(TestFiles.catalog)"] { try? FileManager.default.removeItem(at: directory.appendingPathComponent(stale)) }
        reload = ReloadMonitor(url: directory.appendingPathComponent(ReloadFiles.status))
        controller = ReloadController(directory: directory)
    }

    /// There is a picture of the selected story, or a reason why there is none.
    var isSettled: Bool {
        guard let manager else { return problem != nil || isCancelled || missingPackages != nil || reload.status?.phase == .failed }
        guard let story = manager.selected else { return true }
        return stills[story] != nil || problem != nil || (statuses[story].map { $0.phase != .mounted } ?? false)
    }

    // MARK: Building

    /// Builds, launches and watches. Safe to call again.
    func start() {
        guard starting == nil, !isStopped else { return }
        let roots: [String]
        do { roots = try project.config.watch.map { try project.resolve($0).path } } catch { problem = "\(error)"; return }
        let watcher = ReloadWatcher(filter: PathFilter(roots: roots), builder: SessionBuilder(session: self), host: SessionHost(session: self, directory: directory),
                                    debounce: tools.debounce, log: { _ in })
        self.watcher = watcher
        if !roots.isEmpty {
            let events = FileEventSource.forwarding(roots, to: watcher)
            do { try events.start(); self.events = events } catch { problem = "\(error)" }
        }
        starting = Task { await watcher.start() }
    }

    /// Builds again without a change. `replacingRunning` is for a build that makes the wrong thing by now.
    func rebuild(replacingRunning: Bool = false) {
        guard let watcher else { problem = nil; start(); return }
        Task {
            if replacingRunning { await watcher.cancelBuild() }
            await watcher.reloadRequested()
        }
    }

    func downloadAndBuild() {
        mayDownload = true
        rebuild()
    }

    /// The last build as the manager shows it: waiting for a permission is not a failure of the code.
    var shownStatus: ReloadStatus? {
        var status = reload.status
        if missingPackages != nil, status?.phase == .failed { status?.phase = .idle }
        return status
    }

    /// The host stays as it is; the next change builds again.
    func cancelBuild() { Task { await watcher?.cancelBuild() } }

    /// Stops the host and everything that runs for the project; the state stays on disk.
    func stop() async {
        guard !isStopped else { return }
        isStopped = true
        events?.stop()
        starting?.cancel()
        findingTests?.cancel()
        await tests?.stop()
        await watcher?.stop()
        // The compiler and a download get the time to end; they would go on without the desktop.
        for _ in 0..<60 where isBuilding || findingTests != nil { try? await Task.sleep(for: .milliseconds(50)) }
        store.flush()
    }

    fileprivate func build() async -> CommandResult {
        buildOutput = []
        (isBuilding, isCancelled, missingPackages) = (true, false, nil)
        defer { isBuilding = false }
        // The permission is for one build.
        let mayDownload = mayDownload
        self.mayDownload = false
        let outcome = await tools.builder(project, simulator, mayDownload).build(configuration: configuration) { [weak self] line in Task { @MainActor in self?.append(line) } }
        guard let artifact = outcome.artifact else {
            // The watcher stops a build by cancelling the task this runs in.
            isCancelled = Task.isCancelled
            if outcome.needsDownload, !isCancelled {
                missingPackages = Self.packages(in: outcome.result.output)
            }
            // Without an artifact there is nothing to launch, whatever the exit status says.
            return outcome.result.succeeded ? CommandResult(status: 1, output: "The build produced no preview host. " + outcome.result.output, millis: outcome.result.millis) : outcome.result
        }
        self.artifact = artifact
        return outcome.result
    }

    private func append(_ line: String) {
        buildOutput.append(String(line.prefix(500)))
        if buildOutput.count > 200 { buildOutput.removeFirst(100) }
    }

    // MARK: Host

    /// Starts the last built host next to the running one, which goes only when the new one has shown
    /// a usable catalog.
    fileprivate func relaunch(onlyIfGone: Bool = false) async throws(WireFailure) -> Int32 {
        let result = await launches.run { @MainActor [self] () async -> Result<Int32, WireFailure> in
            // A build may have brought a host while a restart waited for its turn.
            if onlyIfGone, let channel { return .success(channel.hello.process.pid) }
            do throws(WireFailure) { return .success(try await launch()) } catch { return .failure(error) }
        }
        return try result.get()
    }

    private func launch() async throws(WireFailure) -> Int32 {
        guard let artifact, !isStopped else { throw WireFailure(.cancelled, "There is no built preview host to start") }
        // One simulator holds one instance of an app; the new one replaces the old.
        if case .simulatorApp = artifact { await dropHost() }
        if channel == nil { hostPhase = .starting }
        do throws(WireFailure) {
            let facts = await tools.facts(project)
            let new = try await tools.launch(artifact, HostLauncher(toolchain: facts.toolchain, commit: facts.commit))
            do throws(WireFailure) {
                let catalog = try await Self.catalog(of: new)
                guard !isStopped else { throw WireFailure(.cancelled, "The project was closed") }
                try show(catalog, from: new)
            } catch {
                await new.close()
                throw error
            }
        } catch {
            if channel == nil {
                (hostPhase, problem) = (.lost, error.message)
                await watcher?.hostChanged(pid: nil)
            }
            throw error
        }
        return channel?.hello.process.pid ?? 0
    }

    private static func catalog(of channel: any HostChannel) async throws(WireFailure) -> CatalogPayload {
        let late = Task { try await Task.sleep(for: .seconds(20)); await channel.close() }
        defer { late.cancel() }
        for await message in channel.events { if case .catalog(let catalog) = message { return catalog } }
        // The connection has ended, and only an answer says why.
        do { _ = try await channel.request(.ping, timeout: .seconds(1)) } catch { throw WireFailure(error.code, "The preview host sent no catalog. \(error.message)") }
        throw WireFailure(.malformed, "The preview host sent no catalog")
    }

    private func show(_ catalog: CatalogPayload, from new: any HostChannel) throws(WireFailure) {
        let registry: StoryRegistry
        do {
            registry = try StoryRegistry(index: catalog.index, appleIndex: catalog.appleIndex, issues: catalog.issues, platforms: Self.platforms(new.hello.process)) { [weak self] instance in
                AnyView(RemoteStoryView(session: self, story: instance.id))
            }
        } catch { throw WireFailure(.malformed, "The catalog of the preview host is not usable: \(error)") }
        // For tools and scripts that want to know the stories without asking the host.
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? catalog.index.write(to: directory.appendingPathComponent("index.json"), options: .atomic)
        try? catalog.appleIndex.write(to: directory.appendingPathComponent("apple-index.json"), options: .atomic)

        let manager = manager ?? makeManager(registry)
        if self.manager == nil { self.manager = manager } else { manager.replace(registry: registry) }

        let old = channel, window = old.flatMap { HostWindow.frame(of: $0.hello.process.pid) }
        link?.stop()
        // What the old code drew is not what the new code draws, but it is what there is to show until then.
        statuses = [:]
        channel = new
        connection += 1
        let link = HostLink(channel: new, manager: manager, onStill: { [weak self] in self?.keep($1, of: $0) }, onProblem: { [weak self] in self?.problem = $0 })
        self.link = link
        (hostPhase, problem) = (.running, nil)
        link.start()
        Task { [connection] in await listen(to: new, connection) }
        // The person had the window open: the new host's takes its place.
        if let window { Task { await place(window, raise: false) } }
        if let old { Task { await old.close() } }
    }

    /// An iPad also runs what is made for iPhones.
    private static func platforms(_ host: HostProcess) -> [ApplePlatform] { host.platform == .iPadOS ? [.iPadOS, .iOS] : [host.platform] }

    private func makeManager(_ registry: StoryRegistry) -> ManagerState {
        let manager = ManagerState(registry: registry, store: store)
        manager.title = project.config.name
        manager.telemetry.isRemote = true
        manager.reloadController = controller
        manager.tests = TestsModel(stateDirectory: directory)
        manager.profiling = ProfilingModel(client: SessionProfilingClient(session: self))
        manager.previewBar = { [weak self] in AnyView(PreviewBar(session: self)) }
        if let preselected, registry.story(preselected) != nil { manager.selected = preselected }
        return manager
    }

    private func listen(to channel: any HostChannel, _ number: Int) async {
        for await message in channel.events {
            switch message {
            case .storyStatus(let status):
                guard manager?.registry.story(status.story) != nil else { break }
                statuses[status.story] = status
            case .action(let action):
                // The host cuts these too, but its word is not enough.
                manager?.log.record(story: action.story, name: String(action.name.prefix(200)),
                                    arguments: action.arguments.prefix(16).map { String($0.prefix(ActionRecord.maxArgument)) }, time: action.time)
                link?.storyMayHaveChanged()
            case .log(let line): manager?.note(String(line.prefix(1000)))
            default: break
            }
        }
        await hostEnded(channel, number)
    }

    /// The desktop stays as it is, with the last image of every story, and says what happened.
    private func hostEnded(_ channel: any HostChannel, _ number: Int) async {
        guard number == connection, self.channel != nil else { return }
        var reason = "The preview host stopped."
        do { _ = try await channel.request(.ping, timeout: .seconds(1)) } catch { reason = error.message }
        guard number == connection, self.channel != nil else { return }
        await dropHost()
        // Stopping a process takes a while, and a build may have brought the next host meanwhile.
        guard number == connection, self.channel == nil else { return }
        (hostPhase, problem) = (.lost, reason)
        await watcher?.hostChanged(pid: nil)
        restarts.removeAll { $0 < .now - .seconds(60) }
        guard restarts.count < Self.freeRestarts else { return }
        restarts.append(.now)
        await restart()
    }

    /// Starts the last built host again, without a build.
    func restart() async {
        guard !isStopped, artifact != nil else { rebuild(); return }
        let reason = problem
        guard let pid = try? await relaunch(onlyIfGone: true) else { return }
        await watcher?.hostChanged(pid: pid)
        if let reason { manager?.note("\(reason) It was started again.") }
    }

    /// For a host that is there but does not answer.
    func dropAndRestart() async {
        await dropHost()
        restarts = []
        await restart()
    }

    fileprivate func dropHost() async {
        guard let old = channel else { return }
        link?.stop()
        (link, channel, hostPhase) = (nil, nil, .none)
        await old.close()
    }

    private func keep(_ still: Still, of story: StoryId) {
        // Kept so that switching back shows something at once; the host draws it again anyway.
        if stills.count >= Self.maxStills, stills[story] == nil { stills = [:] }
        stills[story] = still
    }

    // MARK: Interactive window

    var hasPreviewWindow: Bool { channel?.welcome.capabilities.contains(.previewWindow) == true }

    /// Raises the host's window over the canvas.
    func openPreviewWindow() {
        guard let manager, let window = NSApplication.shared.mainWindow ?? NSApplication.shared.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else { return }
        let story = manager.selected.flatMap { statuses[$0] }
        Task { await place(HostWindow.placement(over: manager.canvasFrame, in: window, story: CGSize(width: story?.width ?? 0, height: story?.height ?? 0)), raise: true) }
    }

    private func place(_ frame: CGRect, raise: Bool) async {
        guard let channel else { return }
        do throws(WireFailure) {
            _ = try await channel.request(.window(WindowPlacement(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height, raise: raise)), timeout: .seconds(5))
        } catch { if error.code != .disconnected { problem = error.message } }
    }

    // MARK: Tests

    /// Finds the tests, which builds them, and from then on runs what the panel asks for.
    func findTests(downloading: Bool = false) {
        guard tests == nil, !isTesting, !isStopped, let watcher else { return }
        (isTesting, missingTestPackages, problem) = (true, nil, nil)
        findingTests = Task {
            defer { findingTests = nil }
            do throws(ProjectError) {
                let found = try await tools.tests(project, simulator, downloading)
                guard !isStopped else { return }
                // A gate of its own: a long test run must not hold up a build of the host.
                let server = TestServer(source: found.source, options: RunOptions(goldens: found.goldens, artifacts: directory.appendingPathComponent("artifacts")), gate: BuildGate(),
                                        directory: { [directory] in directory }, generation: { await watcher.generation }, log: { _ in })
                tests = server
                await server.start()
            } catch {
                isTesting = false
                if error.needsDownload { missingTestPackages = Self.packages(in: error.message) } else { problem = error.message }
            }
        }
    }

    /// The last line is advice for people at a terminal; here there is a button.
    private static func packages(in message: String) -> String {
        message.split(separator: "\n").filter { !$0.contains(" --resolve") }.suffix(20).map { $0.prefix(300) }.joined(separator: "\n")
    }

    // MARK: Profiling

    fileprivate func setProfiling(_ running: Bool) { link?.isPaused = running }
}

/// The watcher's view of a session. Weak, because the watcher belongs to the session.
private struct SessionBuilder: UILensWatch.HostBuilder {
    weak var session: ProjectSession?
    var summary: String { "preview host" }
    func build() async -> CommandResult { await session?.build() ?? CommandResult(status: 1, output: "The project was closed") }
}

private struct SessionHost: UILensWatch.PreviewHost {
    weak var session: ProjectSession?
    let directory: URL
    func stateDirectory() async throws -> URL { directory }
    func relaunch(reloadStartedAt: Date?) async throws -> Int32? {
        guard let session else { throw WireFailure(.cancelled, "The project was closed") }
        return try await session.relaunch()
    }
    func stop() async { await session?.dropHost() }
}

/// Profiles in whatever host is connected when a run starts, so the panel outlives relaunches.
struct SessionProfilingClient: ProfilingClient {
    weak var session: ProjectSession?

    func readiness() async -> ProfilingReadiness {
        guard let channel = await session?.channel else { return .noHost }
        return await ChannelProfilingClient(channel).readiness()
    }

    func cancel() async { await session?.channel?.cancelExchanges() }

    func profile(_ request: ProfileRequest) -> AsyncThrowingStream<ProfileEvent, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task { @MainActor in
                guard let session, let channel = session.channel else { continuation.finish(throwing: WireFailure(.disconnected, "No preview host is connected")); return }
                session.setProfiling(true)
                defer { session.setProfiling(false) }
                do {
                    for try await event in ChannelProfilingClient(channel).profile(request) { continuation.yield(event) }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// Where the host's window is and where it goes, in screen points from the top left of the main
/// screen. The host is another process, so AppKit here knows nothing about its windows.
@MainActor
enum HostWindow {
    private static var screenHeight: CGFloat { NSScreen.screens.first?.frame.maxY ?? 0 }

    /// The content area of the visible window of `pid`, or nil when it is closed.
    static func frame(of pid: Int32) -> CGRect? {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        guard let bounds = windows.first(where: { $0[kCGWindowOwnerPID] as? Int32 == pid })?[kCGWindowBounds] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
        return CGRect(origin: frame.origin, size: NSWindow.contentRect(forFrameRect: frame, styleMask: [.titled]).size)
    }

    /// Over the canvas, as large as the story needs and the canvas allows.
    static func placement(over canvas: CGRect, in window: NSWindow, story: CGSize) -> CGRect {
        let content = window.contentView?.frame ?? CGRect(origin: .zero, size: window.frame.size)
        let origin = CGPoint(x: window.frame.minX + content.minX + canvas.minX, y: screenHeight - (window.frame.minY + content.maxY) + canvas.minY)
        let size = CGSize(width: min(max(story.width + 64, 320), max(canvas.width - 32, 320)), height: min(max(story.height + 64, 200), max(canvas.height - 60, 200)))
        return CGRect(x: origin.x + (canvas.width - size.width) / 2, y: origin.y + max((canvas.height - size.height) / 2 - 16, 8), width: size.width, height: size.height)
    }
}
#endif
