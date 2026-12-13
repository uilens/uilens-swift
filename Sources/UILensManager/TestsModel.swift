import Foundation
import Observation
import UILensCore

/// The Tests panel's side of `TestFiles` (KMP `TestsState`): it reads what `uilens watch` found and
/// reports, and asks it to run, cancel or find tests again. Runs happen in the watcher, so this
/// works the same in a macOS host and in an iOS app that cannot start processes.
@MainActor
@Observable
public final class TestsModel {
    public private(set) var nodes: [TestNode] = []
    public private(set) var engine: String?
    /// Why discovery or the last run could not happen; nil when they could.
    public private(set) var problem: String?
    public private(set) var log = ""
    public private(set) var hasCatalog = false
    public var selected: TestId? { didSet { if selected != oldValue { onSelect?() } } }
    @ObservationIgnored var onSelect: (() -> Void)?
    public var collapsed: Set<TestId> = []

    private var statuses: [TestId: TestStatus] = [:]
    private var results: [TestId: TestResult] = [:]
    private var tested: [TestId: Int] = [:]
    /// Mode B builds so far, from `status.json`.
    private var generation = 0
    private var request: TestRequest
    private var asked: Set<TestId> = []
    private var cancelAsked = false
    /// The run whose lines are being read, and how far.
    private var readingRun = 0
    private var offset: UInt64 = 0
    private var catalogRevision = -1

    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let statusFile: URL
    @ObservationIgnored private var timer: Timer?

    public init(stateDirectory: URL, polling: Bool = true) {
        folder = stateDirectory.appendingPathComponent(TestFiles.folder)
        statusFile = stateDirectory.appendingPathComponent(ReloadFiles.status)
        request = (try? Data(contentsOf: folder.appendingPathComponent(TestFiles.request)))
            .flatMap { try? JSONDecoder().decode(TestRequest.self, from: $0) } ?? TestRequest()
        // Runs asked for before this launch are over or belong to an earlier host; their lines
        // still fill in results below.
        readingRunFinished = request.run
        poll()
        guard polling else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.poll() } }
    }

    // MARK: Questions the panel asks

    public var running: Bool { request.run > readingRunFinished }
    private var readingRunFinished = 0

    public func node(_ id: TestId) -> TestNode? { nodes.first { $0.id == id } }
    public func result(_ id: TestId) -> TestResult? { results[id] }

    /// Where `id` stands; for a group, what its tests add up to.
    public func status(_ id: TestId) -> TestStatus {
        guard let node = node(id) else { return .notRun }
        if node.isTest { return statuses[id] ?? .notRun }
        return TestSelection.combined(TestSelection.tests(under: [id], in: nodes).map { statuses[$0] ?? .notRun })
    }

    /// A result from before the last Mode B build: the code it tested has changed since.
    public func isStale(_ id: TestId) -> Bool {
        guard let node = node(id) else { return false }
        let ids = node.isTest ? [id] : TestSelection.tests(under: [id], in: nodes)
        return ids.contains { tested[$0].map { $0 < generation } ?? false }
    }

    public func tests(of story: StoryId?) -> [TestId] {
        guard let story else { return [] }
        return TestSelection.tests(of: story, in: nodes)
    }

    /// Rows top to bottom: a group's children follow it unless it is folded. With `story`, only
    /// that story's tests and their groups.
    public func rows(story: StoryId? = nil) -> [(node: TestNode, depth: Int)] {
        let only = story.map { Set(tests(of: $0)) }
        let children = Dictionary(grouping: nodes, by: \.parent)
        var rows: [(TestNode, Int)] = []
        func shown(_ node: TestNode) -> Bool {
            guard let only else { return true }
            return node.isTest ? only.contains(node.id) : TestSelection.tests(under: [node.id], in: nodes).contains(where: only.contains)
        }
        func add(_ parent: TestId?, _ depth: Int) {
            for node in children[parent] ?? [] where shown(node) {
                rows.append((node, depth))
                if !node.isTest, !collapsed.contains(node.id) { add(node.id, depth + 1) }
            }
        }
        add(nil, 0)
        return rows
    }

    // MARK: Asks

    /// Runs `ids` (groups expand to their tests) and only them; nothing while a run goes on.
    public func run(_ ids: [TestId]) {
        guard !running else { return }
        let tests = ids.isEmpty ? nodes.filter(\.isTest).map(\.id) : TestSelection.tests(under: ids, in: nodes)
        guard !tests.isEmpty else { return }
        problem = nil
        asked = Set(tests)
        cancelAsked = false
        for id in tests {
            statuses[id] = .queued
            results[id] = nil
            tested[id] = nil
        }
        request.run += 1
        request.ids = ids.isEmpty ? [] : tests
        write()
    }

    public func runAll() { run([]) }

    public func cancel() {
        guard running else { return }
        cancelAsked = true
        request.cancel = request.run
        write()
    }

    public func findAgain() {
        request.discover += 1
        write()
    }

    private func write() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(request).write(to: folder.appendingPathComponent(TestFiles.request), options: .atomic)
    }

    // MARK: Reading

    func poll() {
        if let data = try? Data(contentsOf: statusFile), let status = try? JSONDecoder().decode(ReloadStatus.self, from: data), status.generation != generation {
            generation = status.generation
        }
        readCatalog()
        readRun()
        if let data = try? Data(contentsOf: folder.appendingPathComponent(TestFiles.log)) {
            // The tail is enough to see why a run failed; the whole log can be megabytes.
            let text = String(decoding: data.suffix(16_384), as: UTF8.self)
            if text != log { log = text }
        }
    }

    private func readCatalog() {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(TestFiles.catalog)),
              let catalog = try? JSONDecoder().decode(TestCatalog.self, from: data), catalog.revision != catalogRevision else { return }
        catalogRevision = catalog.revision
        hasCatalog = true
        engine = catalog.engine
        nodes = catalog.nodes
        if let issue = catalog.problem { problem = issue }
        // Results of tests that are gone are dropped; those of the rest stay.
        let known = Set(nodes.map(\.id))
        statuses = statuses.filter { known.contains($0.key) || asked.contains($0.key) }
        results = results.filter { known.contains($0.key) || asked.contains($0.key) }
        if let selected, !known.contains(selected) { self.selected = nil }
    }

    private func readRun() {
        let url = folder.appendingPathComponent(TestFiles.run)
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        // A shorter file is a new watcher session's.
        if size < offset {
            offset = 0
            (statuses, results, tested) = ([:], [:], [:])
        }
        try? handle.seek(toOffset: offset)
        let data = handle.readDataToEndOfFile()
        guard let end = data.lastIndex(of: 10) else { return }
        offset += UInt64(end - data.startIndex + 1)
        for line in data[data.startIndex...end].split(separator: 10) {
            guard let parsed = try? JSONDecoder().decode(TestRunLine.self, from: Data(line)) else { continue }
            apply(parsed)
        }
    }

    private func apply(_ line: TestRunLine) {
        if line.run != readingRun {
            readingRun = line.run
            // Lines of a run this host did not ask for (an earlier session's) still show results.
            if line.run > request.run { request.run = line.run }
        }
        switch line.event {
        case .discovered(let found): nodes = found
        case .registered(let node): if self.node(node.id) == nil { nodes.append(node) }
        case .started(let id): statuses[id] = .running
        case .finished(let id, let result):
            statuses[id] = result.status
            results[id] = result
            tested[id] = line.generation
        case .runFailed(let message): problem = message
        case .done:
            readingRunFinished = max(readingRunFinished, line.run)
            guard line.run == request.run else { return }
            // A test still waiting when the run ends was cancelled, or never started because the
            // engine could not.
            let leftover: TestStatus = cancelAsked ? .cancelled : (problem == nil ? .cancelled : .notRun)
            for id in asked where statuses[id] == .queued || statuses[id] == .running {
                statuses[id] = leftover
                if leftover.isFinal, let done = try? TestResult(status: leftover) { results[id] = done }
            }
            asked = []
        }
    }
}
