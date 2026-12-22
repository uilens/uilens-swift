import Foundation

/// The Tests panel and `uilens watch` talk through files in the host's state directory, next to
/// `status.json`: an iOS app cannot start `xcodebuild`, and a macOS host should not have to.
public enum TestFiles {
    public static let folder = "tests"
    /// Written by the watcher: the tests it found.
    public static let catalog = "catalog.json"
    /// Written by the host: what to run, cancel or find again.
    public static let request = "request.json"
    /// Written by the watcher: the current run, one `TestRunLine` per line.
    public static let run = "run.jsonl"
    /// Written by the watcher: everything the engine printed during the current run.
    public static let log = "run.log"
}

public struct TestCatalog: Codable, Hashable, Sendable {
    /// What the panel calls the engine, such as "swift test".
    public var engine: String
    public var nodes: [TestNode]
    /// Why discovery failed; nil when it worked.
    public var problem: String?
    /// Bumped on every discovery, so the panel can tell a new catalog from the one it has.
    public var revision: Int
    public init(engine: String, nodes: [TestNode], problem: String? = nil, revision: Int) {
        (self.engine, self.nodes, self.problem, self.revision) = (engine, nodes, problem, revision)
    }
}

/// Counters rather than flags: the watcher acts when a counter grows, so a request is never lost
/// or repeated because a file was read twice.
public struct TestRequest: Codable, Hashable, Sendable {
    public var run: Int
    /// The tests of the latest run request; empty means every test.
    public var ids: [TestId]
    /// Equal to `run` cancels that run.
    public var cancel: Int
    public var discover: Int
    public init(run: Int = 0, ids: [TestId] = [], cancel: Int = 0, discover: Int = 0) {
        (self.run, self.ids, self.cancel, self.discover) = (run, ids, cancel, discover)
    }
}

public struct TestRunLine: Codable, Hashable, Sendable {
    /// The `TestRequest.run` this line belongs to.
    public var run: Int
    /// The Mode B build generation the run tested; a later build makes its results stale.
    public var generation: Int
    public var event: TestEvent
    public init(run: Int, generation: Int, event: TestEvent) { (self.run, self.generation, self.event) = (run, generation, event) }
}

/// Which tests a request means, as the panel and `uilens test` both ask for them.
public enum TestSelection {
    /// The tests of `ids`: a test itself, every test under a group.
    public static func tests(under ids: [TestId], in nodes: [TestNode]) -> [TestId] {
        let children = Dictionary(grouping: nodes, by: \.parent)
        var result: [TestId] = [], seen: Set<TestId> = []
        func visit(_ id: TestId) {
            guard let node = nodes.first(where: { $0.id == id }) else { return }
            if node.isTest {
                if seen.insert(id).inserted { result.append(id) }
            } else {
                for child in children[id] ?? [] { visit(child.id) }
            }
        }
        ids.forEach(visit)
        return result
    }

    /// What the statuses of a group's tests add up to: the most pressing one (KMP `combined`).
    public static func combined(_ statuses: [TestStatus]) -> TestStatus {
        if statuses.isEmpty { return .notRun }
        for status in [TestStatus.running, .queued, .failed, .cancelled, .notRun] where statuses.contains(status) { return status }
        return statuses.allSatisfy { $0 == .skipped } ? .skipped : .passed
    }

    /// The tests that say they are about `story`, or whose groups say so (KMP `testsOf`).
    public static func tests(of story: StoryId, in nodes: [TestNode]) -> [TestId] {
        let byId = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return nodes.filter { node in
            guard node.isTest else { return false }
            var current: TestNode? = node
            while let n = current {
                if n.stories.contains(story) { return true }
                current = n.parent.flatMap { byId[$0] }
            }
            return false
        }.map(\.id)
    }
}
