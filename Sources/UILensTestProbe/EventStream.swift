import Foundation
import UILensCore

/// Reads the Swift Testing JSON event stream (`--event-stream-output-path`, version 0) and turns
/// it into KMP `TestEvent`s. Only the fields the panel needs are decoded; unknown records and
/// kinds are ignored so a newer toolchain degrades to fewer details, not to a broken run.
public struct EventStreamReader {
    struct Record: Decodable {
        var kind: String
        var payload: Payload
    }

    struct Payload: Decodable {
        // `test` records
        var id: String?
        var kind: String?
        var name: String?
        var displayName: String?
        var sourceLocation: Location?
        // `event` records
        var testID: String?
        var instant: Instant?
        var messages: [Message]?
        var issue: IssuePayload?
    }

    struct Location: Decodable {
        var _filePath: String?
        var fileID: String?
        var line: Int
        var column: Int
    }

    struct Instant: Decodable { var since1970: Double }
    struct Message: Decodable { var symbol: String; var text: String }
    struct IssuePayload: Decodable {
        var isKnown: Bool?
        var _severity: String?
        var sourceLocation: Location?
    }

    /// A test or suite as the stream describes it.
    public struct Described: Hashable, Sendable {
        public var id: TestId
        public var isTest: Bool
        public var name: String
        public var file: String?
        public var line: Int?
        public var column: Int?
    }

    private var started: [TestId: Double] = [:]
    private var problems: [TestId: [String]] = [:]
    private var cancelled: Set<TestId> = []
    public private(set) var described: [TestId: Described] = [:]
    /// Tests that reached a final state in this stream.
    public private(set) var finished: Set<TestId> = []

    public init() {}

    /// The events one line of the stream adds; most lines add none.
    public mutating func read(_ line: String) -> [TestEvent] {
        guard let data = line.data(using: .utf8), let record = try? JSONDecoder().decode(Record.self, from: data) else { return [] }
        let p = record.payload
        if record.kind == "test", let raw = p.id {
            let id = TestId.stable(raw)
            let isTest = p.kind == "function"
            described[id] = Described(id: id, isTest: isTest, name: p.displayName ?? p.name ?? raw,
                                      file: p.sourceLocation?._filePath, line: p.sourceLocation?.line, column: p.sourceLocation?.column)
            return []
        }
        guard record.kind == "event", let raw = p.testID, let kind = p.kind else { return [] }
        let id = TestId.stable(raw)
        // Suites report too; the panel derives a group's status from its tests.
        guard described[id]?.isTest ?? true else { return [] }
        let at = p.instant?.since1970 ?? 0
        switch kind {
        case "testStarted":
            started[id] = at
            problems[id] = nil
            return [.started(id: id)]
        case "issueRecorded":
            // Warnings (such as a recorded golden) and known issues do not fail a test.
            let warning = p.issue?._severity == "warning" || p.messages?.first?.symbol == "warning"
            guard p.issue?.isKnown != true, !warning else { return [] }
            var text = (p.messages ?? []).map(\.text).joined(separator: "\n")
            if let location = p.issue?.sourceLocation, let file = location.fileID {
                text = "\(file):\(location.line): \(text)"
            }
            problems[id, default: []].append(text)
            return []
        case "testCancelled":
            cancelled.insert(id)
            return []
        case "testSkipped":
            finished.insert(id)
            let reason = p.messages?.first?.text
            return [.finished(id: id, result: Self.result(.skipped, millis: 0, message: reason))]
        case "testEnded":
            finished.insert(id)
            let millis = started[id].map { Int(((at - $0) * 1000).rounded()) } ?? 0
            if cancelled.contains(id) {
                // A test that cancels itself has nothing to check here (no golden for this
                // platform): a skip. Cancelling a whole run is the panel's, and never comes here.
                return [.finished(id: id, result: Self.result(.skipped, millis: millis, message: p.messages?.first?.text))]
            }
            if let issues = problems[id], !issues.isEmpty {
                return [.finished(id: id, result: Self.result(.failed, millis: millis, message: issues.joined(separator: "\n\n")))]
            }
            return [.finished(id: id, result: Self.result(.passed, millis: millis, message: nil))]
        default:
            return []
        }
    }

    static func result(_ status: TestStatus, millis: Int, message: String?) -> TestResult {
        // swiftlint:disable:next force_try
        try! TestResult(status: status, durationMillis: millis, message: message) // every status here is final
    }
}
