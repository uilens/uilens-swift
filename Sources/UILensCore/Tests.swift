import Foundation

/// Test model shared by the probe and the Tests panel. Field and case names match KMP `Tests.kt`
/// so a run recorded by either tool can be replayed by the other.
public struct TestId: Hashable, Sendable, Codable, Comparable, CustomStringConvertible {
    public let value: String
    public init(_ value: String) { self.value = value }
    public init(from decoder: Decoder) throws { value = try decoder.singleValueContainer().decode(String.self) }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(value)
    }
    public var description: String { value }
    public static func < (a: TestId, b: TestId) -> Bool { a.value < b.value }
}

/// A group (suite, class) or a single test.
public struct TestNode: Hashable, Sendable, Codable {
    public var id: TestId
    public var name: String
    public var parent: TestId?
    public var isTest: Bool
    public var stories: [StoryId]
    public var location: String?

    public init(id: TestId, name: String, parent: TestId? = nil, isTest: Bool = true, stories: [StoryId] = [], location: String? = nil) {
        (self.id, self.name, self.parent, self.isTest, self.stories, self.location) = (id, name, parent, isTest, stories, location)
    }

    private enum CodingKeys: String, CodingKey { case id, name, parent, isTest, stories, location }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(id: c.decode(TestId.self, forKey: .id), name: c.decode(String.self, forKey: .name),
                      parent: c.decodeIfPresent(TestId.self, forKey: .parent), isTest: c.decodeIfPresent(Bool.self, forKey: .isTest) ?? true,
                      stories: c.decodeIfPresent([StoryId].self, forKey: .stories) ?? [], location: c.decodeIfPresent(String.self, forKey: .location))
    }
}

public enum TestStatus: String, Codable, Hashable, Sendable, CaseIterable {
    case notRun = "NotRun", queued = "Queued", running = "Running", passed = "Passed"
    case failed = "Failed", skipped = "Skipped", cancelled = "Cancelled"

    public var word: String {
        switch self {
        case .notRun: "Not run"
        default: rawValue
        }
    }

    public var glyph: String {
        switch self {
        case .notRun: "○"
        case .queued: "◷"
        case .running: "▶"
        case .passed: "✓"
        case .failed: "✕"
        case .skipped: "⊘"
        case .cancelled: "■"
        }
    }

    public var isFinal: Bool { [.passed, .failed, .skipped, .cancelled].contains(self) }
}

public enum ArtifactRole: String, Codable, Hashable, Sendable { case expected = "Expected", actual = "Actual", diff = "Diff", other = "Other" }

public struct TestArtifact: Hashable, Sendable, Codable {
    public var role: ArtifactRole
    public var path: String
    public var name: String
    public init(role: ArtifactRole, path: String, name: String? = nil) {
        (self.role, self.path, self.name) = (role, path, name ?? role.rawValue.lowercased())
    }
}

public struct TestResult: Hashable, Sendable, Codable {
    public var status: TestStatus
    public var durationMillis: Int
    public var message: String?
    public var trace: String?
    public var artifacts: [TestArtifact]

    public init(status: TestStatus, durationMillis: Int = 0, message: String? = nil, trace: String? = nil, artifacts: [TestArtifact] = []) throws(ModelError) {
        guard status.isFinal else { throw ModelError("A result is final, not \(status.rawValue)") }
        (self.status, self.durationMillis, self.message, self.trace, self.artifacts) = (status, durationMillis, message, trace, artifacts)
    }
}

/// One line of the probe's JSON-lines stream: `{"type": "finished", ...}`.
public enum TestEvent: Hashable, Sendable {
    case discovered(nodes: [TestNode])
    case registered(node: TestNode)
    case started(id: TestId)
    case finished(id: TestId, result: TestResult)
    case runFailed(message: String)
    case done
}

extension TestEvent: Codable {
    private enum CodingKeys: String, CodingKey { case type, nodes, node, id, result, message }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "discovered": self = .discovered(nodes: try c.decode([TestNode].self, forKey: .nodes))
        case "registered": self = .registered(node: try c.decode(TestNode.self, forKey: .node))
        case "started": self = .started(id: try c.decode(TestId.self, forKey: .id))
        case "finished": self = .finished(id: try c.decode(TestId.self, forKey: .id), result: try c.decode(TestResult.self, forKey: .result))
        case "failed-to-run": self = .runFailed(message: try c.decode(String.self, forKey: .message))
        case "done": self = .done
        case let unknown: throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "Unknown test event \"\(unknown)\"")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .discovered(let nodes): try c.encode("discovered", forKey: .type); try c.encode(nodes, forKey: .nodes)
        case .registered(let node): try c.encode("registered", forKey: .type); try c.encode(node, forKey: .node)
        case .started(let id): try c.encode("started", forKey: .type); try c.encode(id, forKey: .id)
        case .finished(let id, let result):
            try c.encode("finished", forKey: .type); try c.encode(id, forKey: .id); try c.encode(result, forKey: .result)
        case .runFailed(let message): try c.encode("failed-to-run", forKey: .type); try c.encode(message, forKey: .message)
        case .done: try c.encode("done", forKey: .type)
        }
    }

    /// One compact JSON line, as the probe writes it.
    public func jsonLine() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }
}
