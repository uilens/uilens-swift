import Foundation
import Testing
import UILensCore
@testable import UILensTestProbe

@Suite struct EventStreamTests {
    func line(_ json: String) -> String { json }

    @Test func mapsStartedPassedFailedSkippedAndSelfCancelled() {
        var reader = EventStreamReader()
        let id = "M.S/a()/F.swift:3:6"
        let lines = [
            #"{"kind":"test","payload":{"id":"M.S","kind":"suite","name":"S","sourceLocation":{"line":1,"column":2}},"version":0}"#,
            #"{"kind":"test","payload":{"id":"\#(id)","kind":"function","name":"a()","sourceLocation":{"line":3,"column":6}},"version":0}"#,
            #"{"kind":"event","payload":{"kind":"testStarted","testID":"M.S","instant":{"since1970":1}},"version":0}"#,
            #"{"kind":"event","payload":{"kind":"testStarted","testID":"\#(id)","instant":{"since1970":10}},"version":0}"#,
            #"{"kind":"event","payload":{"kind":"issueRecorded","testID":"\#(id)","issue":{"isKnown":false,"sourceLocation":{"fileID":"M/F.swift","line":4,"column":1}},"messages":[{"symbol":"fail","text":"Expectation failed"}]},"version":0}"#,
            #"{"kind":"event","payload":{"kind":"testEnded","testID":"\#(id)","instant":{"since1970":10.25}},"version":0}"#,
            #"{"kind":"event","payload":{"kind":"testSkipped","testID":"M.S/b()/F.swift:9:6","messages":[{"symbol":"skip","text":"off"}]},"version":0}"#,
            #"{"kind":"event","payload":{"kind":"testStarted","testID":"M.S/c()/F.swift:12:6","instant":{"since1970":20}},"version":0}"#,
            #"{"kind":"event","payload":{"kind":"testCancelled","testID":"M.S/c()/F.swift:12:6"},"version":0}"#,
            #"{"kind":"event","payload":{"kind":"testEnded","testID":"M.S/c()/F.swift:12:6","instant":{"since1970":20},"messages":[{"symbol":"skip","text":"No golden"}]},"version":0}"#,
            #"{"kind":"event","payload":{"kind":"testEnded","testID":"M.S","instant":{"since1970":30}},"version":0}"#,
            "not json",
        ]
        let events = lines.flatMap { reader.read($0) }
        let a = TestId("M.S/a()")
        #expect(events.first == .started(id: a))
        guard case .finished(let fa, let ra) = events[1] else { Issue.record("no finish for a"); return }
        #expect(fa == a && ra.status == .failed && ra.durationMillis == 250)
        #expect(ra.message?.contains("M/F.swift:4: Expectation failed") == true)
        guard case .finished(_, let rb) = events[2], case .finished(_, let rc) = events[4] else { Issue.record("missing b or c"); return }
        #expect(rb.status == .skipped && rb.message == "off")
        #expect(rc.status == .skipped && rc.message == "No golden")
        #expect(events.count == 5, "suites report nothing of their own")
    }

    @Test func stableIdsDropTheSourceLocation() {
        #expect(TestId.stable("M.S/a()/F.swift:3:6") == TestId("M.S/a()"))
        #expect(TestId.stable("M.S") == TestId("M.S"))
        #expect(TestId.stable("M.Outer/Inner") == TestId("M.Outer/Inner"))
    }
}

@Suite struct TreeAndSelectionTests {
    @Test func groupsFollowModulesAndSuites() {
        let tests = [TestNode(id: TestId("M.S/a()"), name: "a()"), TestNode(id: TestId("M.Outer/Inner/b()"), name: "b()")]
        let nodes = TestTreeBuilder.nodes(tests: tests, groupNames: [TestId("M.S"): "Nice name"])
        let byId = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
        #expect(byId[TestId("M")]?.isTest == false)
        #expect(byId[TestId("M.S")]?.name == "Nice name")
        #expect(byId[TestId("M.S/a()")]?.parent == TestId("M.S"))
        #expect(byId[TestId("M.Outer/Inner")]?.parent == TestId("M.Outer"))
        #expect(byId[TestId("M.Outer")]?.parent == TestId("M"))
        #expect(TestSelection.tests(under: [TestId("M")], in: nodes) == [TestId("M.S/a()"), TestId("M.Outer/Inner/b()")])
    }

    @Test func storyTestsIncludeThoseOfSuitesThatNameIt() throws {
        let story = try StoryId("design-system/card--default")
        let nodes = [
            TestNode(id: TestId("M.S"), name: "S", isTest: false, stories: [story]),
            TestNode(id: TestId("M.S/a()"), name: "a()", parent: TestId("M.S")),
            TestNode(id: TestId("M.T/b()"), name: "b()", parent: nil, stories: [story]),
            TestNode(id: TestId("M.T/c()"), name: "c()"),
        ]
        #expect(TestSelection.tests(of: story, in: nodes) == [TestId("M.S/a()"), TestId("M.T/b()")])
    }

    @Test func combinedStatusIsTheMostPressing() {
        #expect(TestSelection.combined([.passed, .failed, .running]) == .running)
        #expect(TestSelection.combined([.passed, .failed]) == .failed)
        #expect(TestSelection.combined([.skipped, .skipped]) == .skipped)
        #expect(TestSelection.combined([.skipped, .passed]) == .passed)
        #expect(TestSelection.combined([]) == .notRun)
    }

    @Test func filterMatchesExactIdsOnly() throws {
        let regex = try NSRegularExpression(pattern: SwiftPMTests.filter([TestId("M.S/a()")]))
        func matches(_ s: String) -> Bool { regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }
        #expect(matches("M.S/a()/F.swift:3:6"))
        #expect(matches("M.S/a()"))
        #expect(!matches("M.S/ab()/F.swift:3:6"))
        #expect(!matches("XM.S/a()"))
    }
}

@Suite struct StoriesScannerTests {
    @Test func readsTheAttributeAtTheLocation() {
        let source = """
        @Suite(.stories("a/b--c"))
        struct S {
            @Test(.stories("a/b--d", "a/b--e"),
                  .tags(.x))
            func t() {}
            @Test func plain() { foo(.stories("x/y--z")) }
        }
        """
        let lines = source.split(separator: "\n", omittingEmptySubsequences: false)
        #expect(StoriesScanner.stories(in: StoriesScanner.attribute(from: lines[0...])).map(\.value) == ["a/b--c"])
        #expect(StoriesScanner.stories(in: StoriesScanner.attribute(from: lines[2...])).map(\.value) == ["a/b--d", "a/b--e"])
        // `@Test func` has no arguments: the body's calls are not the attribute's.
        #expect(StoriesScanner.stories(in: StoriesScanner.attribute(from: lines[5...])).isEmpty)
    }

    @Test func findsAttributesByNameForXcodeEnumeration() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try """
        @Suite(.stories("s/t--u"))
        struct Snaps {
            @Test(.stories("a/b--c"))
            func banner() throws {}
        }
        """.write(to: root.appendingPathComponent("Snaps.swift"), atomically: true, encoding: .utf8)
        let scanner = SourceStories(root: root)
        #expect(scanner.stories(ofFunction: "banner()", inType: "Snaps").map(\.value) == ["a/b--c"])
        #expect(scanner.stories(ofType: "Snaps").map(\.value) == ["s/t--u"])
        #expect(scanner.stories(ofFunction: "missing()", inType: "Snaps").isEmpty)
    }
}

@Suite struct XcodeParsingTests {
    @Test func enumerationBecomesTargetsTypesAndTests() throws {
        let json = #"{"errors":[],"values":[{"kind":"plan","name":"P","children":[{"kind":"target","name":"AppTests","children":[{"kind":"class","name":"Snaps","children":[{"kind":"test","name":"banner()"}]}]},{"kind":"target","name":"AppUITests","children":[{"kind":"class","name":"UI","children":[{"kind":"test","name":"testFlow"}]}]}]}]}"#
        let nodes = try XcodeTests.nodes(enumeration: Data(json.utf8), sources: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let tests = nodes.filter(\.isTest).map(\.id.value)
        #expect(tests == ["AppTests/Snaps/banner()", "AppUITests/UI/testFlow"])
        #expect(nodes.first { $0.id.value == "AppTests/Snaps/banner()" }?.parent == TestId("AppTests/Snaps"))
        #expect(nodes.first { $0.id.value == "AppTests/Snaps" }?.parent == TestId("AppTests"))
    }

    @Test func resultBundleStatusesAndMessages() throws {
        let json = #"{"testNodes":[{"name":"P","nodeType":"Test Plan","children":[{"name":"AppTests","nodeType":"Unit test bundle","children":[{"name":"Snaps","nodeType":"Test Suite","children":[{"name":"banner()","nodeType":"Test Case","nodeIdentifierURL":"test://com.apple.xcode/P/AppTests/Snaps/banner()","result":"Failed","durationInSeconds":0.5,"children":[{"name":"Snaps.swift:9: Expectation failed","nodeType":"Failure Message"}]},{"name":"ok()","nodeType":"Test Case","nodeIdentifierURL":"test://com.apple.xcode/P/AppTests/Snaps/ok()","result":"Passed","durationInSeconds":0.01},{"name":"later()","nodeType":"Test Case","nodeIdentifierURL":"test://com.apple.xcode/P/AppTests/Snaps/later()","result":"Skipped"}]}]}]}]}"#
        let results = try XcodeTests.results(json: Data(json.utf8))
        #expect(results[TestId("AppTests/Snaps/banner()")]?.status == .failed)
        #expect(results[TestId("AppTests/Snaps/banner()")]?.durationMillis == 500)
        #expect(results[TestId("AppTests/Snaps/banner()")]?.message == "Snaps.swift:9: Expectation failed")
        #expect(results[TestId("AppTests/Snaps/ok()")]?.status == .passed)
        #expect(results[TestId("AppTests/Snaps/later()")]?.status == .skipped)
    }

    @Test func captureIdsBecomeXcodeIds() {
        #expect(XcodeTests.xcodeId(TestId("AppTests.Snaps/banner()")) == TestId("AppTests/Snaps/banner()"))
        #expect(XcodeTests.xcodeId(TestId("AppTests/Snaps/banner()")) == TestId("AppTests/Snaps/banner()"))
    }

    @Test func consoleStartsMatchUniqueNamesAndXCTestCases() {
        let console = XcodeConsole(planned: [TestId("A/S/one()"), TestId("A/S/dup()"), TestId("B/T/dup()")])
        #expect(console.started("◇ Test one() started.") == [TestId("A/S/one()")])
        #expect(console.started("◇ Test dup() started.").isEmpty, "ambiguous names wait for the result bundle")
        #expect(console.started("Test Case '-[AppUITests.UI testFlow]' started.") == [TestId("AppUITests/UI/testFlow")])
    }

    @Test func xctestConsoleFailuresCarryTheirMessage() {
        let console = XCTestConsole()
        _ = console.read("/x/F.swift:12: error: -[M.C testA] : XCTAssertEqual failed")
        let events = console.read("Test Case '-[M.C testA]' failed (0.250 seconds).")
        guard case .finished(let id, let result) = events.first else { Issue.record("no finish"); return }
        #expect(id == TestId("M.C/testA") && result.status == .failed && result.durationMillis == 250)
        #expect(result.message == "/x/F.swift:12: XCTAssertEqual failed")
    }
}

@Suite struct GoldenKeyTests {
    @Test func pathSeparatesEveryAxis() throws {
        let key = GoldenKey(platform: "ios", osMajor: 27, idiom: "phone", renderer: .xib, appearance: "dark",
                            viewport: try Viewport(width: 390, height: 844), scale: 3, story: try StoryId("ds/banner--default"))
        #expect(key.relativePath == "ios-27/phone/dark@3x/390x844/ds.banner--default.xib.png")
        #expect(SnapshotSettings.artifactFolder(for: TestId("M.S/a()")) == "M.S-a--")
    }
}

@Suite struct ServerTests {
    /// A source that records what it was asked to run and finishes each test at once.
    final class FakeSource: TestSource, @unchecked Sendable {
        let lock = NSLock()
        var runs: [[TestId]] = []
        var name: String { "fake" }
        func discover() async throws -> [TestNode] {
            TestTreeBuilder.nodes(tests: [TestNode(id: TestId("M.S/a()"), name: "a()"), TestNode(id: TestId("M.S/b()"), name: "b()")])
        }
        func run(_ ids: [TestId], options: RunOptions, emit: @escaping @Sendable (TestEvent) -> Void) async {
            lock.withLock { runs.append(ids) }
            for id in ids {
                emit(.started(id: id))
                emit(.finished(id: id, result: try! TestResult(status: .passed)))
            }
            emit(.done)
        }
    }

    @Test func runsOnlyWhatTheRequestAsksForAndOnlyNewRequests() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let tests = dir.appendingPathComponent(TestFiles.folder)
        try FileManager.default.createDirectory(at: tests, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // A request from an earlier session must not run again.
        try JSONEncoder().encode(TestRequest(run: 5, ids: [TestId("M.S/a()")])).write(to: tests.appendingPathComponent(TestFiles.request))
        let source = FakeSource()
        let server = TestServer(source: source, options: RunOptions(artifacts: dir.appendingPathComponent("a")), gate: .init(),
                                directory: { dir }, generation: { 7 }, log: { _ in })
        await server.start()
        try await waitFor { FileManager.default.fileExists(atPath: tests.appendingPathComponent(TestFiles.catalog).path) }
        try await Task.sleep(for: .milliseconds(700))
        #expect(source.runs.isEmpty)
        try JSONEncoder().encode(TestRequest(run: 6, ids: [TestId("M.S/b()")])).write(to: tests.appendingPathComponent(TestFiles.request))
        let runFile = tests.appendingPathComponent(TestFiles.run)
        try await waitFor { ((try? String(contentsOf: runFile, encoding: .utf8)) ?? "").contains("done") }
        await server.stop()
        #expect(source.runs == [[TestId("M.S/b()")]])
        let lines = try String(contentsOf: runFile, encoding: .utf8).split(separator: "\n").map { try JSONDecoder().decode(TestRunLine.self, from: Data($0.utf8)) }
        #expect(lines.allSatisfy { $0.run == 6 && $0.generation == 7 })
    }

    func waitFor(_ condition: @escaping () -> Bool) async throws {
        for _ in 0..<100 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        Issue.record("timed out")
    }
}
