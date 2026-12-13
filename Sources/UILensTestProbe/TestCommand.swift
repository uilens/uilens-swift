#if os(macOS)
import Foundation
import UILensCore

/// `uilens test`: one run, printed for people, optionally recorded as JSON lines, with an exit
/// status for CI (0 nothing failed, 1 a test failed, 2 the run itself failed).
public struct TestCommand: Sendable {
    let source: any TestSource
    let options: RunOptions
    let events: URL?
    let list: Bool
    let only: [TestId]
    let story: String?

    public init(source: any TestSource, options: RunOptions, events: URL?, list: Bool, only: [TestId], story: String?) {
        (self.source, self.options, self.events, self.list, self.only, self.story) = (source, options, events, list, only, story)
    }

    public func run() async -> Int32 {
        let out = Output(events: events)
        var ids: [TestId] = []
        if list || story != nil || !only.isEmpty {
            let nodes: [TestNode]
            do { nodes = try await source.discover() } catch {
                out.print("Finding tests failed: \(error)")
                out.event(.runFailed(message: "\(error)"))
                return 2
            }
            out.event(.discovered(nodes: nodes))
            if list {
                for node in nodes where node.isTest {
                    let stories = node.stories.isEmpty ? "" : "  [\(node.stories.map(\.value).joined(separator: ", "))]"
                    out.print("\(node.id.value)\(stories)")
                }
                return 0
            }
            if let story {
                guard let id = try? StoryId(story) else { out.print("Not a story ID: \(story)"); return 64 }
                ids += TestSelection.tests(of: id, in: nodes)
            }
            ids += TestSelection.tests(under: only, in: nodes).filter { !ids.contains($0) }
            guard !ids.isEmpty else {
                out.print("No tests match.")
                return 1
            }
        }
        let tally = Tally()
        await source.run(ids, options: options) { event in
            out.event(event)
            tally.add(event)
            switch event {
            case .finished(let id, let result):
                out.print("\(result.status.glyph) \(id.value)  \(result.durationMillis) ms")
                if result.status == .failed || result.status == .skipped, let message = result.message {
                    out.print(message.split(separator: "\n").map { "    \($0)" }.joined(separator: "\n"))
                }
                for artifact in result.artifacts { out.print("    \(artifact.role.rawValue.lowercased()): \(artifact.path)") }
            case .runFailed(let message):
                out.print("The run failed:\n\(message)")
            default: break
            }
        }
        out.print(tally.summary)
        return tally.code
    }
}

private final class Tally: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [TestStatus: Int] = [:]
    private var runFailed = false

    func add(_ event: TestEvent) {
        lock.lock(); defer { lock.unlock() }
        switch event {
        case .finished(_, let result): counts[result.status, default: 0] += 1
        case .runFailed: runFailed = true
        default: break
        }
    }

    var summary: String {
        lock.lock(); defer { lock.unlock() }
        return [TestStatus.passed, .failed, .skipped].map { "\(counts[$0] ?? 0) \($0.word.lowercased())" }.joined(separator: ", ")
    }

    var code: Int32 {
        lock.lock(); defer { lock.unlock() }
        if runFailed { return 2 }
        return (counts[.failed] ?? 0) > 0 ? 1 : 0
    }
}

private final class Output: @unchecked Sendable {
    private let lock = NSLock()
    private let handle: FileHandle?

    init(events: URL?) {
        if let events {
            FileManager.default.createFile(atPath: events.path, contents: nil)
            handle = try? FileHandle(forWritingTo: events)
        } else {
            handle = nil
        }
    }

    func print(_ text: String) {
        lock.lock(); defer { lock.unlock() }
        Swift.print(text)
        fflush(stdout)
    }

    func event(_ event: TestEvent) {
        guard let handle, let line = try? event.jsonLine() else { return }
        lock.lock(); defer { lock.unlock() }
        handle.write(Data((line + "\n").utf8))
    }
}
#endif
