import Foundation
import UILensCore

/// A test framework seen through the probe (KMP `TestAdapter`): it finds tests and runs a chosen
/// set, reporting KMP `TestEvent`s. Assertions stay in the framework the tests already use.
public protocol TestSource: Sendable {
    /// What the panel calls the engine, such as "swift test".
    var name: String { get }
    func discover() async throws -> [TestNode]
    /// Runs exactly `ids` (every test when empty). Cancelling the task stops the run; tests that
    /// never finished are the caller's to mark cancelled.
    func run(_ ids: [TestId], options: RunOptions, emit: @escaping @Sendable (TestEvent) -> Void) async
}

public struct RunOptions: Sendable {
    /// Write goldens instead of comparing (`--record`). Never on by default.
    public var record: Bool
    /// Root of the goldens, for captures compared on the Mac.
    public var goldens: URL?
    /// Root of the per-test artifact folders.
    public var artifacts: URL
    /// Every line the engine prints, for the run log.
    public var log: (@Sendable (String) -> Void)?

    public init(record: Bool = false, goldens: URL? = nil, artifacts: URL, log: (@Sendable (String) -> Void)? = nil) {
        (self.record, self.goldens, self.artifacts, self.log) = (record, goldens, artifacts, log)
    }
}

/// Builds the group tree from leaf IDs: `Module.Suite/test()` sits under `Module.Suite`, which
/// sits under `Module`; nested suites (`Module.Outer/Inner`) nest the same way.
enum TestTreeBuilder {
    static func nodes(tests: [TestNode], groupNames: [TestId: String] = [:], groupStories: [TestId: [StoryId]] = [:]) -> [TestNode] {
        var groups: [TestId: TestNode] = [:]
        var order: [TestId] = []
        func ensure(_ id: TestId) {
            guard groups[id] == nil else { return }
            let parent = parentOf(id)
            if let parent { ensure(parent) }
            let fallback = id.value.split(separator: "/").last.map { String($0.split(separator: ".").last ?? $0) } ?? id.value
            groups[id] = TestNode(id: id, name: groupNames[id] ?? fallback, parent: parent, isTest: false,
                                  stories: groupStories[id] ?? [])
            order.append(id)
        }
        var leaves: [TestNode] = []
        for var test in tests {
            test.parent = parentOf(test.id)
            if let parent = test.parent { ensure(parent) }
            leaves.append(test)
        }
        return order.compactMap { groups[$0] } + leaves
    }

    /// `A.B/c()` → `A.B`; `A.B` → `A`; `A` → none.
    static func parentOf(_ id: TestId) -> TestId? {
        let value = id.value
        if let slash = value.lastIndex(of: "/") { return TestId(String(value[..<slash])) }
        if let dot = value.firstIndex(of: ".") { return TestId(String(value[..<dot])) }
        return nil
    }
}

/// Finds `.stories("…")` in the attribute that starts at a test's or suite's source location.
/// Reading the source mirrors KMP reading `@StoryTest` by reflection: nothing has to run.
public enum StoriesScanner {
    public static func stories(file: String?, line: Int?, cache: inout [String: [Substring]]) -> [StoryId] {
        guard let file, let line, line > 0 else { return [] }
        if cache[file] == nil {
            cache[file] = ((try? String(contentsOfFile: file, encoding: .utf8)) ?? "").split(separator: "\n", omittingEmptySubsequences: false)
        }
        guard let lines = cache[file], line <= lines.count else { return [] }
        return stories(in: attribute(from: lines[(line - 1)...]))
    }

    /// The text of the attribute's argument list, balanced, at most 40 lines.
    static func attribute(from lines: ArraySlice<Substring>) -> String {
        var depth = 0, text = "", opened = false
        for line in lines.prefix(40) {
            for character in line {
                if character == "(" { depth += 1; opened = true }
                if opened { text.append(character) }
                if character == ")" {
                    depth -= 1
                    if opened, depth == 0 { return text }
                }
                // A declaration before any parenthesis: the attribute has no arguments.
                if !opened, character == "{" { return "" }
            }
            text.append("\n")
        }
        return text
    }

    static func stories(in attribute: String) -> [StoryId] {
        guard let call = attribute.range(of: ".stories(") else { return [] }
        let rest = attribute[call.upperBound...]
        let args = rest[..<(rest.firstIndex(of: ")") ?? rest.endIndex)]
        let literal = try? Regex(#""([^"\\]*)""#)
        var ids: [StoryId] = []
        for match in args.matches(of: literal!) {
            if let value = match.output[1].substring, let id = try? StoryId(String(value)), !ids.contains(id) { ids.append(id) }
        }
        return ids
    }
}
