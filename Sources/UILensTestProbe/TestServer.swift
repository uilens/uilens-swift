#if os(macOS)
import Foundation
import UILensCore
import UILensWatch

/// Serves the Tests panel through `TestFiles` in the host's state directory: discovers once at
/// start and on request, runs what the panel asks for, one run at a time, and cancels on request.
public actor TestServer {
    private let source: any TestSource
    private let options: RunOptions
    private let gate: BuildGate
    private let directory: @Sendable () async -> URL?
    private let generation: @Sendable () async -> Int
    private let log: @Sendable (String) -> Void

    private var seen = TestRequest()
    private var requestSeen = false
    private var revision = 0
    private var running: (run: Int, task: Task<Void, Never>)?
    private var poller: Task<Void, Never>?
    private var sessionStarted = false

    public init(source: any TestSource, options: RunOptions, gate: BuildGate,
                directory: @escaping @Sendable () async -> URL?, generation: @escaping @Sendable () async -> Int,
                log: @escaping @Sendable (String) -> Void) {
        (self.source, self.options, self.gate, self.directory, self.generation, self.log) = (source, options, gate, directory, generation, log)
    }

    public func start() {
        poller = Task { [weak self] in
            await self?.discover()
            while !Task.isCancelled {
                await self?.poll()
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
    }

    public func stop() {
        poller?.cancel()
        running?.task.cancel()
    }

    private func folder() async -> URL? {
        guard let base = await directory() else { return nil }
        let url = base.appendingPathComponent(TestFiles.folder)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func discover() async {
        log("Finding tests (\(source.name))")
        let catalog: TestCatalog
        do {
            let nodes = try await gate.run { [source] in
                do { return Result<[TestNode], ProbeError>.success(try await source.discover()) } catch { return .failure(ProbeError("\(error)")) }
            }.get()
            revision += 1
            catalog = TestCatalog(engine: source.name, nodes: nodes, revision: revision)
            log("Found \(nodes.filter(\.isTest).count) tests")
        } catch {
            revision += 1
            catalog = TestCatalog(engine: source.name, nodes: [], problem: "\(error)", revision: revision)
            log("Finding tests failed: \(error)")
        }
        guard let folder = await folder(), let data = try? JSONEncoder().encode(catalog) else { return }
        try? data.write(to: folder.appendingPathComponent(TestFiles.catalog), options: .atomic)
        // Results of an earlier session carry build generations that no longer mean anything.
        if !sessionStarted {
            FileManager.default.createFile(atPath: folder.appendingPathComponent(TestFiles.run).path, contents: nil)
            sessionStarted = true
        }
    }

    private func poll() async {
        guard let folder = await folder() else { return }
        let url = folder.appendingPathComponent(TestFiles.request)
        defer { requestSeen = true }
        guard let data = try? Data(contentsOf: url), let request = try? JSONDecoder().decode(TestRequest.self, from: data) else { return }
        let old = seen
        seen = request
        // A request left over from an earlier session is history, not a new ask.
        guard requestSeen else { return }
        if request.cancel > old.cancel, let running, running.run == request.cancel {
            log("Cancelling test run \(running.run)")
            running.task.cancel()
        }
        if request.discover > old.discover, running == nil { await discover() }
        if request.run > old.run, running == nil { await begin(request.run, ids: request.ids, folder: folder) }
    }

    private func begin(_ run: Int, ids: [TestId], folder: URL) async {
        let generation = await generation()
        let lines = folder.appendingPathComponent(TestFiles.run)
        let logFile = folder.appendingPathComponent(TestFiles.log)
        // Runs of this session accumulate, so a relaunched host shows every result, the latest
        // last; a new session starts empty because its build generations start again.
        if !FileManager.default.fileExists(atPath: lines.path) {
            FileManager.default.createFile(atPath: lines.path, contents: nil)
        }
        FileManager.default.createFile(atPath: logFile.path, contents: nil)
        let writer = LineWriter(lines: lines, log: logFile, artifacts: folder.appendingPathComponent("artifacts"))
        log(ids.isEmpty ? "Running every test" : "Running \(ids.count) test(s)")
        var options = options
        let parentLog = options.log
        options.log = { line in writer.log(line); parentLog?(line) }
        let task = Task { [source, gate, options] in
            await gate.run {
                await source.run(ids, options: options) { event in
                    writer.append(TestRunLine(run: run, generation: generation, event: event))
                }
            }
            self.finished(run)
        }
        running = (run, task)
    }

    private func finished(_ run: Int) {
        if running?.run == run { running = nil }
        log("Test run \(run) finished")
    }
}

/// Appends run lines and log lines; the panel reads both while the run goes on.
final class LineWriter: @unchecked Sendable {
    private let lock = NSLock()
    private let lines: FileHandle?
    private let logHandle: FileHandle?
    private let artifacts: URL

    init(lines: URL, log: URL, artifacts: URL) {
        self.lines = try? FileHandle(forWritingTo: lines)
        _ = try? self.lines?.seekToEnd()
        logHandle = try? FileHandle(forWritingTo: log)
        self.artifacts = artifacts
    }

    /// Copies a finished test's images next to the run file. An iOS host sees its own data
    /// container under the same path as the Mac does, but not necessarily the project's folders.
    private func localized(_ line: TestRunLine) -> TestRunLine {
        guard case .finished(let id, var result) = line.event, !result.artifacts.isEmpty else { return line }
        let fm = FileManager.default
        let folder = artifacts.appendingPathComponent(SnapshotSettings.artifactFolder(for: id))
        try? fm.removeItem(at: folder)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        result.artifacts = result.artifacts.enumerated().map { index, artifact in
            let name = SnapshotSettings.artifactFolder(for: TestId(artifact.name))
            let copy = folder.appendingPathComponent("\(index)-\(name).png")
            guard (try? fm.copyItem(at: URL(fileURLWithPath: artifact.path), to: copy)) != nil else { return artifact }
            return TestArtifact(role: artifact.role, path: copy.path, name: artifact.name)
        }
        var line = line
        line.event = .finished(id: id, result: result)
        return line
    }

    deinit {
        try? lines?.close()
        try? logHandle?.close()
    }

    func append(_ line: TestRunLine) {
        let line = localized(line)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(line) else { return }
        lock.lock(); defer { lock.unlock() }
        lines?.write(data + Data("\n".utf8))
    }

    func log(_ text: String) {
        lock.lock(); defer { lock.unlock() }
        logHandle?.write(Data((text + "\n").utf8))
    }
}
#endif
