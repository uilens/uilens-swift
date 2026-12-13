import Foundation
import Observation
import UILensCore
import UILensRuntime

/// Options the catalog reads from its command line. `uilens watch` passes them on relaunch so
/// the new process comes back to the same story and state.
public struct LaunchOptions: Sendable {
    public var stateFile: URL
    public var statusFile: URL?
    public var select: StoryId?
    public var writeIndex: URL?
    /// Saves a PNG of the catalog window after it settles, then quits (evidence and CI).
    public var snapshot: URL?
    /// When the change that triggered this relaunch was saved (`uilens watch`), for the
    /// change-to-preview timing.
    public var reloadStartedAt: Date?

    /// `status.json`, `control.json` and `timings.jsonl` live next to the state file.
    public var stateDirectory: URL { stateFile.deletingLastPathComponent() }

    public static func parse(_ arguments: [String] = CommandLine.arguments, appName: String) -> LaunchOptions {
        func value(_ flag: String) -> String? {
            guard let i = arguments.firstIndex(of: flag), i + 1 < arguments.count else { return nil }
            return arguments[i + 1]
        }
        let env = ProcessInfo.processInfo.environment
        let stateDir = value("--state-dir") ?? env["UILENS_STATE_DIR"]
        let state = stateDir.map { URL(fileURLWithPath: $0).appendingPathComponent(ReloadFiles.snapshot) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("UILens/\(appName)/\(ReloadFiles.snapshot)")
        // The watcher writes status.json beside the state file by default; on iOS that is the only
        // place both sides can reach (the app container).
        let status = (value("--status") ?? env["UILENS_STATUS_FILE"]).map(URL.init(fileURLWithPath:))
            ?? state.deletingLastPathComponent().appendingPathComponent(ReloadFiles.status)
        return LaunchOptions(stateFile: state, statusFile: status,
                             select: value("--select").flatMap { try? StoryId($0) }, writeIndex: value("--write-index").map(URL.init(fileURLWithPath:)),
                             snapshot: value("--snapshot").map(URL.init(fileURLWithPath:)),
                             reloadStartedAt: value("--reload-started").flatMap(Double.init).map { Date(timeIntervalSince1970: $0 / 1000) })
    }
}

/// Saves the manager snapshot to a JSON file, coalescing bursts such as slider drags.
public final class FileStore: ManagerStore, @unchecked Sendable {
    let url: URL
    private let queue = DispatchQueue(label: "uilens.filestore")
    private var pending: Data?
    private var scheduled = false

    public init(url: URL) { self.url = url }

    public func load() -> Data? { try? Data(contentsOf: url) }

    public func save(_ data: Data) {
        queue.async { [self] in
            pending = data
            guard !scheduled else { return }
            scheduled = true
            queue.asyncAfter(deadline: .now() + 0.25) { [self] in
                scheduled = false
                guard let data = pending else { return }
                pending = nil
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    /// Writes any pending snapshot now; called before the app quits.
    public func flush() {
        queue.sync {
            guard let data = pending else { return }
            pending = nil
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }
}

/// Polls the watcher's status file; a missing or unreadable file means no watcher.
@MainActor
@Observable
public final class ReloadMonitor {
    public private(set) var status: ReloadStatus?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private let url: URL?
    @ObservationIgnored private var lastData: Data?

    public init(url: URL?) {
        self.url = url
        guard url != nil else { return }
        poll()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.poll() } }
    }

    private func poll() {
        guard let url, let data = try? Data(contentsOf: url), data != lastData else { return }
        lastData = data
        status = try? JSONDecoder().decode(ReloadStatus.self, from: data)
    }
}

/// The host's side of `control.json`: the Auto toggle (watch opt-out) and the Reload button.
@MainActor
@Observable
public final class ReloadController {
    public private(set) var control: ReloadControl
    @ObservationIgnored private let url: URL

    public init(directory: URL) {
        url = directory.appendingPathComponent(ReloadFiles.control)
        control = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(ReloadControl.self, from: $0) } ?? ReloadControl()
    }

    public var paused: Bool {
        get { control.paused }
        set { control.paused = newValue; write() }
    }

    public func requestReload() {
        control.reloadRequests += 1
        write()
    }

    private func write() {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(control).write(to: url, options: .atomic)
    }
}

/// Writes `index.json` (KMP schema 1) and `apple-index.json` for a registry (KMP `IndexMain`).
@MainActor
public enum IndexWriter {
    public static func write(_ registry: StoryRegistry, to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try registry.index().encode().write(to: directory.appendingPathComponent("index.json"), options: .atomic)
        try registry.appleIndex().encode().write(to: directory.appendingPathComponent("apple-index.json"), options: .atomic)
    }
}

/// Startup shared by the macOS and iOS shells: parse options, answer `--write-index` and quit,
/// otherwise build the manager state from the saved snapshot and the requested story.
@MainActor
public enum CatalogBootstrap {
    public static func start(_ title: String, stories: [any UILensStoriesType.Type]) -> (LaunchOptions, FileStore, ManagerState) {
        let options = LaunchOptions.parse(appName: title)
        let registry = StoryRegistry(stories)
        if let directory = options.writeIndex {
            do {
                try IndexWriter.write(registry, to: directory)
                print("Wrote \(registry.stories.count) stories to \(directory.path)")
                exit(registry.issues.isEmpty ? 0 : 2)
            } catch {
                FileHandle.standardError.write(Data("Cannot write the index: \(error)\n".utf8))
                exit(1)
            }
        }
        let store = FileStore(url: options.stateFile)
        let state = ManagerState(registry: registry, store: store)
        state.title = title
        state.reloadStartedAt = options.reloadStartedAt
        state.timingsFile = options.stateDirectory.appendingPathComponent(ReloadFiles.timings)
        state.reloadController = ReloadController(directory: options.stateDirectory)
        state.tests = TestsModel(stateDirectory: options.stateDirectory)
        if let id = options.select, registry.story(id) != nil { state.selected = id }
        flushOnTermination(store)
        return (options, store, state)
    }

    // `uilens watch` and `simctl launch --terminate-running-process` stop the host with SIGTERM,
    // which skips the app's own quit path; flush the debounced state so the relaunch restores it.
    private static func flushOnTermination(_ store: FileStore) {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler {
            store.flush()
            exit(0)
        }
        source.resume()
        terminationSource = source
    }
    private static var terminationSource: DispatchSourceSignal?
}
