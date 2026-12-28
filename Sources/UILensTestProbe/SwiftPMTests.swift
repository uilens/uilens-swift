#if os(macOS)
import Foundation
import UILensCore
import UILensWatch

/// The tests of a Swift package through `swift test`. Swift Testing tests come from its JSON event
/// stream; XCTest tests, which the stream does not carry, from `swift test list` and the console.
public struct SwiftPMTests: TestSource {
    public let package: URL
    /// More `swift test` options, such as a scratch directory of its own.
    public var options: [String] = []
    public var name: String { "swift test" }

    public init(package: URL) { self.package = package }

    public func discover() async throws -> [TestNode] {
        let stream = FileManager.default.temporaryDirectory.appendingPathComponent("uilens-list-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: stream) }
        let result = await Command.run(["xcrun", "swift", "test", "list"] + self.options + ["--event-stream-output-path", stream.path, "--event-stream-version", "0"],
                                       in: package)
        guard result.succeeded else { throw ProbeError("swift test list failed:\n\(DiagnosticParser.summary(of: result.output))") }
        var reader = EventStreamReader()
        for line in ((try? String(contentsOf: stream, encoding: .utf8)) ?? "").split(separator: "\n") { _ = reader.read(String(line)) }
        return Self.nodes(described: Array(reader.described.values), listed: result.output)
    }

    static func nodes(described: [EventStreamReader.Described], listed: String) -> [TestNode] {
        var cache: [String: [Substring]] = [:]
        var tests: [TestNode] = []
        var groupNames: [TestId: String] = [:], groupStories: [TestId: [StoryId]] = [:]
        for item in described.sorted(by: { $0.id < $1.id }) {
            let stories = StoriesScanner.stories(file: item.file, line: item.line, cache: &cache)
            if item.isTest {
                let location = item.file.map { "\(URL(fileURLWithPath: $0).lastPathComponent):\(item.line ?? 0)" }
                tests.append(TestNode(id: item.id, name: item.name, isTest: true, stories: stories, location: location))
            } else {
                groupNames[item.id] = item.name
                groupStories[item.id] = stories
            }
        }
        // `swift test list` prints XCTest methods as `Module.Class/testName`; the stream has none.
        let known = Set(tests.map(\.id))
        for line in listed.split(separator: "\n") {
            let text = line.trimmingCharacters(in: .whitespaces)
            guard text.range(of: #"^[A-Za-z_][\w]*\.[\w.]+/test\w*$"#, options: .regularExpression) != nil else { continue }
            let id = TestId(text)
            if !known.contains(id) { tests.append(TestNode(id: id, name: String(text.split(separator: "/").last!), isTest: true)) }
        }
        return TestTreeBuilder.nodes(tests: tests, groupNames: groupNames, groupStories: groupStories)
    }

    public func run(_ ids: [TestId], options: RunOptions, emit: @escaping @Sendable (TestEvent) -> Void) async {
        let stream = FileManager.default.temporaryDirectory.appendingPathComponent("uilens-run-\(UUID().uuidString).jsonl")
        FileManager.default.createFile(atPath: stream.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: stream) }
        Self.clearArtifacts(of: ids, in: options.artifacts)
        var arguments = ["xcrun", "swift", "test"] + self.options + ["--event-stream-output-path", stream.path, "--event-stream-version", "0"]
        if !ids.isEmpty { arguments += ["--filter", Self.filter(ids)] }
        var environment = [SnapshotSettings.artifactsKey: options.artifacts.path]
        if options.record { environment[SnapshotSettings.recordKey] = "1" }

        let tail = StreamTail(url: stream)
        let console = XCTestConsole()
        let state = RunState(artifacts: options.artifacts, emit: emit)
        let follower = Task {
            // The stream is a growing file: follow it while the run lasts.
            while !Task.isCancelled {
                for line in tail.newLines() { state.stream(line) }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        let result = await Command.run(arguments, in: package, environment: environment) { line in
            options.log?(line)
            for event in console.read(line) { state.forward(event) }
        }
        follower.cancel()
        for line in tail.newLines() { state.stream(line) }
        if !result.succeeded, state.finishedCount == 0, !Task.isCancelled {
            emit(.runFailed(message: "swift test exited with \(result.status):\n\(DiagnosticParser.summary(of: result.output))"))
        }
        emit(.done)
    }

    /// Exact IDs: Swift Testing matches `Module.Suite/name()` followed by its source location.
    static func filter(_ ids: [TestId]) -> String {
        "^(" + ids.map { NSRegularExpression.escapedPattern(for: $0.value) }.joined(separator: "|") + ")(/|$)"
    }

    static func clearArtifacts(of ids: [TestId], in root: URL) {
        let fm = FileManager.default
        if ids.isEmpty { try? fm.removeItem(at: root); return }
        for id in ids { try? fm.removeItem(at: root.appendingPathComponent(SnapshotSettings.artifactFolder(for: id))) }
    }
}

/// Reads what a growing file gained since the last call, a whole line at a time.
final class StreamTail: @unchecked Sendable {
    private let url: URL
    private var offset: UInt64 = 0
    private var pending = Data()
    private let lock = NSLock()

    init(url: URL) { self.url = url }

    func newLines() -> [String] {
        lock.lock(); defer { lock.unlock() }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        try? handle.seek(toOffset: offset)
        let data = handle.readDataToEndOfFile()
        offset += UInt64(data.count)
        pending.append(data)
        var lines: [String] = []
        while let newline = pending.firstIndex(of: 10) {
            lines.append(String(decoding: pending[pending.startIndex..<newline], as: UTF8.self))
            pending.removeSubrange(pending.startIndex...newline)
        }
        return lines
    }
}

/// One run's progress: stream lines in, events out, with artifacts attached to finished tests.
final class RunState: @unchecked Sendable {
    private let lock = NSLock()
    private var reader = EventStreamReader()
    private let artifacts: URL
    private let emit: @Sendable (TestEvent) -> Void
    private(set) var finishedCount = 0

    init(artifacts: URL, emit: @escaping @Sendable (TestEvent) -> Void) { (self.artifacts, self.emit) = (artifacts, emit) }

    func stream(_ line: String) {
        lock.lock()
        let events = reader.read(line)
        lock.unlock()
        for event in events { forward(event) }
    }

    func forward(_ event: TestEvent) {
        var event = event
        if case .finished(let id, var result) = event {
            lock.lock(); finishedCount += 1; lock.unlock()
            result.artifacts += ArtifactFinder.artifacts(of: id, in: artifacts)
            event = .finished(id: id, result: result)
        }
        emit(event)
    }
}

/// The images a test left in its artifact folder: one subfolder per comparison.
public enum ArtifactFinder {
    public static func artifacts(of test: TestId, in root: URL) -> [TestArtifact] {
        let folder = root.appendingPathComponent(SnapshotSettings.artifactFolder(for: test))
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: folder.path) else { return [] }
        var found: [TestArtifact] = []
        for entry in entries.sorted() {
            let dir = folder.appendingPathComponent(entry)
            for (file, role) in [("expected.png", ArtifactRole.expected), ("actual.png", .actual), ("diff.png", .diff)] {
                let path = dir.appendingPathComponent(file).path
                if fm.fileExists(atPath: path) { found.append(TestArtifact(role: role, path: path, name: "\(entry) \(role.rawValue.lowercased())")) }
            }
        }
        return found
    }
}

/// XCTest progress lines, as `swift test` and `xcodebuild` print them.
final class XCTestConsole: @unchecked Sendable {
    private let lock = NSLock()
    private var failures: [TestId: [String]] = [:]
    // Test Case '-[Module.Class testName]' started. / passed (0.001 seconds). / failed (…)
    private let caseLine = try! NSRegularExpression(pattern: #"^Test Case '-\[([\w.]+) (\w+)\]' (started|passed|failed|skipped)(?: \((\d+(?:\.\d+)?) seconds\))?"#)
    // /path/File.swift:12: error: -[Module.Class testName] : XCTAssertEqual failed …
    private let failureLine = try! NSRegularExpression(pattern: #"^(.*?:\d+): error: -\[([\w.]+) (\w+)\] : (.*)$"#)
    /// Prefix such as `Target/` for xcodebuild, which names tests `Target/Class/method`.
    private let idPrefix: (String) -> String

    init(idPrefix: @escaping (String) -> String = { _ in "" }) { self.idPrefix = idPrefix }

    func read(_ line: String) -> [TestEvent] {
        let range = NSRange(line.startIndex..., in: line)
        if let m = failureLine.firstMatch(in: line, range: range) {
            let id = testId(line, m, 2, 3)
            lock.lock(); failures[id, default: []].append("\(group(line, m, 1)): \(group(line, m, 4))"); lock.unlock()
            return []
        }
        guard let m = caseLine.firstMatch(in: line, range: range) else { return [] }
        let id = testId(line, m, 1, 2)
        let millis = Int(((Double(group(line, m, 4)) ?? 0) * 1000).rounded())
        switch group(line, m, 3) {
        case "started": return [.started(id: id)]
        case "passed": return [.finished(id: id, result: EventStreamReader.result(.passed, millis: millis, message: nil))]
        case "skipped": return [.finished(id: id, result: EventStreamReader.result(.skipped, millis: millis, message: nil))]
        default:
            lock.lock(); let text = failures.removeValue(forKey: id)?.joined(separator: "\n"); lock.unlock()
            return [.finished(id: id, result: EventStreamReader.result(.failed, millis: millis, message: text))]
        }
    }

    private func testId(_ line: String, _ m: NSTextCheckingResult, _ cls: Int, _ method: Int) -> TestId {
        let type = group(line, m, cls)
        return TestId(idPrefix(type) + "\(type)/\(group(line, m, method))")
    }

    private func group(_ line: String, _ m: NSTextCheckingResult, _ i: Int) -> String {
        guard let r = Range(m.range(at: i), in: line) else { return "" }
        return String(line[r])
    }
}

public struct ProbeError: Error, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}
#endif
