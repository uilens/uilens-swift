import Foundation
import Testing
import UILensCore
@testable import UILensManager

@MainActor
@Suite struct TestsModelTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var tests: URL { dir.appendingPathComponent(TestFiles.folder) }
    let a = TestId("M.S/a()"), b = TestId("M.S/b()")

    func prepare(generation: Int = 1) throws {
        try FileManager.default.createDirectory(at: tests, withIntermediateDirectories: true)
        let nodes = [TestNode(id: TestId("M.S"), name: "S", isTest: false, stories: [try StoryId("ds/card--default")]),
                     TestNode(id: a, name: "a()", parent: TestId("M.S")), TestNode(id: b, name: "b()", parent: TestId("M.S"))]
        try JSONEncoder().encode(TestCatalog(engine: "swift test", nodes: nodes, revision: 1)).write(to: tests.appendingPathComponent(TestFiles.catalog))
        try status(generation)
    }

    func status(_ generation: Int) throws {
        try ReloadStatus(phase: .succeeded, generation: generation).encoded().write(to: dir.appendingPathComponent(ReloadFiles.status))
    }

    func append(_ lines: [TestRunLine]) throws {
        let url = tests.appendingPathComponent(TestFiles.run)
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        for line in lines { handle.write(try JSONEncoder().encode(line) + Data("\n".utf8)) }
        try handle.close()
    }

    func request() throws -> TestRequest {
        try JSONDecoder().decode(TestRequest.self, from: Data(contentsOf: tests.appendingPathComponent(TestFiles.request)))
    }

    @Test func runAsksForExactlyTheTestsAndShowsThemQueuedThenFinished() throws {
        try prepare()
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = TestsModel(stateDirectory: dir, polling: false)
        let card = try StoryId("ds/card--default")
        #expect(model.hasCatalog && model.tests(of: card) == [a, b])
        model.run([TestId("M.S")])
        let first = try request()
        #expect(first.run == 1 && first.ids == [a, b])
        #expect(model.status(a) == .queued && model.running)
        try append([TestRunLine(run: 1, generation: 1, event: .started(id: a)),
                    TestRunLine(run: 1, generation: 1, event: .finished(id: a, result: try TestResult(status: .failed, durationMillis: 12, message: "boom")))])
        model.poll()
        #expect(model.status(a) == .failed && model.result(a)?.message == "boom")
        #expect(model.status(TestId("M.S")) == .queued, "b is still waiting")
        try append([TestRunLine(run: 1, generation: 1, event: .done)])
        model.poll()
        #expect(!model.running)
        #expect(model.status(b) == .cancelled, "a test the run never reached")
        // Re-running one test asks for that test alone.
        model.run([a])
        let second = try request()
        #expect(second.run == 2 && second.ids == [a])
    }

    @Test func cancelAsksForTheRunningRun() throws {
        try prepare()
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = TestsModel(stateDirectory: dir, polling: false)
        model.runAll()
        #expect(try request().ids.isEmpty, "every test")
        model.cancel()
        #expect(try request().cancel == 1)
    }

    @Test func aLaterBuildMakesResultsStaleAndANewSessionClearsThem() throws {
        try prepare(generation: 3)
        defer { try? FileManager.default.removeItem(at: dir) }
        try append([TestRunLine(run: 1, generation: 3, event: .finished(id: a, result: try TestResult(status: .passed)))])
        let model = TestsModel(stateDirectory: dir, polling: false)
        #expect(model.status(a) == .passed && !model.isStale(a))
        try status(4)
        model.poll()
        #expect(model.isStale(a) && model.isStale(TestId("M.S")) && !model.isStale(b))
        // The watcher starts a new session with an empty run file.
        FileManager.default.createFile(atPath: tests.appendingPathComponent(TestFiles.run).path, contents: nil)
        model.poll()
        #expect(model.status(a) == .notRun)
    }

    @Test func rowsFoldAndFilterByStory() throws {
        try prepare()
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = TestsModel(stateDirectory: dir, polling: false)
        #expect(model.rows().map(\.node.id) == [TestId("M.S"), a, b])
        model.collapsed.insert(TestId("M.S"))
        #expect(model.rows().map(\.node.id) == [TestId("M.S")])
        let other = try StoryId("other/x--y")
        #expect(model.rows(story: other).isEmpty)
    }
}
