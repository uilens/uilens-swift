import Foundation
import Testing
import UILensCore
@testable import UILensWatch

struct PathFilterTests {
    let filter = PathFilter(roots: ["/work/app/Sources", "/work/app/Resources"])

    @Test func acceptsSourcesInsideTheAllowlist() {
        #expect(filter.accepts("/work/app/Sources/Button.swift"))
        #expect(filter.accepts("/work/app/Resources/Notice.xib"))
        #expect(filter.accepts("/work/app/Resources/Main.storyboard"))
        #expect(filter.accepts("/work/app/Resources/Colors.xcassets/Accent.colorset/Contents.json"))
        #expect(filter.accepts("/work/app/Resources/brand.tokens.json"))
    }

    @Test func rejectsEverythingElse() {
        #expect(!filter.accepts("/work/app/Package.swift"), "outside the allowlist")
        #expect(!filter.accepts("/work/app/SourcesExtra/A.swift"), "a sibling with the same prefix")
        #expect(!filter.accepts("/work/app/Sources/.build/debug/A.swift"))
        #expect(!filter.accepts("/work/app/Sources/DerivedData/A.swift"))
        #expect(!filter.accepts("/work/app/Sources/.uilens/status.json"))
        #expect(!filter.accepts("/work/app/Sources/README.md"))
        #expect(!filter.accepts("/work/app/Sources/.Button.swift.swp"))
        #expect(!filter.accepts("/work/app/Sources/Button.swift~"))
        #expect(!filter.accepts("/work/app/Sources/../Package.swift"), "dot-dot does not escape the allowlist")
    }
}

struct CoalescerTests {
    let t0 = Date(timeIntervalSince1970: 1_000)

    @Test func waitsForQuietThenHandsOverOneBatch() throws {
        var c = ChangeCoalescer(debounce: 0.3)
        // An atomic save: temp file renamed over the original, three events within 20 ms.
        c.record(["/a/B.swift"], at: t0)
        c.record(["/a/B.swift"], at: t0 + 0.01)
        c.record(["/a/C.swift", "/a/B.swift"], at: t0 + 0.02)
        #expect(c.take(at: t0 + 0.2) == nil, "still inside the debounce window")
        let taken = c.take(at: t0 + 0.33)
        let batch = try #require(taken)
        #expect(batch.paths == ["/a/B.swift", "/a/C.swift"])
        #expect(batch.firstChangeAt == t0, "timing starts at the first save")
        #expect(c.isEmpty)
        #expect(c.take(at: t0 + 5) == nil)
    }

    @Test func aLaterSaveExtendsTheWindow() {
        var c = ChangeCoalescer(debounce: 0.3)
        c.record(["/a/B.swift"], at: t0)
        c.record(["/a/B.swift"], at: t0 + 0.25)
        #expect(c.take(at: t0 + 0.4) == nil)
        #expect(c.take(at: t0 + 0.56) != nil)
    }
}

struct RebuildQueueTests {
    @Test func holdsAtMostOneWaitingBatch() {
        let t0 = Date(timeIntervalSince1970: 0)
        var q = RebuildQueue()
        let first = ChangeBatch(paths: ["/a"], firstChangeAt: t0)
        #expect(q.submit(first) == first)
        #expect(q.submit(ChangeBatch(paths: ["/b"], firstChangeAt: t0 + 1)) == nil)
        #expect(q.submit(ChangeBatch(paths: ["/c", "/b"], firstChangeAt: t0 + 2, manual: true)) == nil)
        let next = q.finish()
        #expect(next?.paths == ["/b", "/c"])
        #expect(next?.firstChangeAt == t0 + 1)
        #expect(next?.manual == true)
        #expect(q.finish() == nil)
        #expect(q.running == nil)
    }
}

struct DiagnosticParserTests {
    @Test func readsLocatedErrorsOnceEach() {
        let output = """
        [1/4] Compiling DesignSystemKit DSCard.swift
        /work/Kit/Sources/DesignSystemKit/SwiftUI/DSCard.swift:14:9: error: cannot find 'Txt' in scope
        12 |   var body: some View {
        /work/Kit/Sources/DesignSystemKit/SwiftUI/DSCard.swift:14:9: error: cannot find 'Txt' in scope
        /work/Kit/Sources/DesignSystemKit/SwiftUI/DSCard.swift:20:1: warning: unused variable
        /work/Kit/Resources/Notice.xib:7: error: unknown class
        error: fatalError
        """
        let errors = DiagnosticParser.errors(in: output)
        #expect(errors.count == 2)
        #expect(errors[0] == ReloadStatus.Diagnostic(file: "/work/Kit/Sources/DesignSystemKit/SwiftUI/DSCard.swift", line: 14, column: 9, message: "cannot find 'Txt' in scope"))
        #expect(errors[1].file.hasSuffix("Notice.xib") && errors[1].line == 7 && errors[1].column == 0)
    }

    @Test func readsColoredOutput() {
        let output = "\u{1B}[1m/work/Kit/A.swift:3:7: \u{1B}[0m\u{1B}[0;1;31merror: \u{1B}[0m\u{1B}[1mno such thing\u{1B}[0m\u{1B}[0m"
        #expect(DiagnosticParser.errors(in: output) == [ReloadStatus.Diagnostic(file: "/work/Kit/A.swift", line: 3, column: 7, message: "no such thing")])
    }

    @Test func readsTheNewBuildSystemFormat() {
        let output = """
        error: /tmp/uilens/Kit/Sources/DesignSystemKit/SwiftUI/DSCard.swift:34:13 expected initial value after '='
        error: SwiftDriver DesignSystemKit normal arm64 com.apple.xcode.tools.swift.compiler failed with a nonzero exit code.
        error: Build failed
        """
        let errors = DiagnosticParser.errors(in: output)
        #expect(errors == [ReloadStatus.Diagnostic(file: "/tmp/uilens/Kit/Sources/DesignSystemKit/SwiftUI/DSCard.swift", line: 34, column: 13,
                                                   message: "expected initial value after '='")])
    }

    @Test func summarisesUnlocatedFailures() {
        let summary = DiagnosticParser.summary(of: "Building...\nld: symbol not found\nerror: link command failed\n")
        #expect(summary.contains("link command failed"))
    }
}

struct StatusFileTests {
    @Test func oldStatusFilesStillDecode() throws {
        let status = try JSONDecoder().decode(ReloadStatus.self, from: Data(#"{"phase":"failed","message":"x"}"#.utf8))
        #expect(status.phase == .failed && status.generation == 0 && status.diagnostics.isEmpty)
        let roundTrip = try JSONDecoder().decode(ReloadStatus.self, from: try ReloadStatus(phase: .succeeded, generation: 3, hostPID: 42).encoded())
        #expect(roundTrip.generation == 3 && roundTrip.hostPID == 42)
    }
}

// MARK: - The watcher with a fake build and host

final class FakeBuilder: HostBuilder, @unchecked Sendable {
    private let lock = NSLock()
    private var results: [CommandResult]
    private(set) var builds = 0
    init(_ results: [CommandResult]) { self.results = results }
    var summary: String { "fake" }
    func build() async -> CommandResult {
        try? await Task.sleep(for: .milliseconds(30))
        return lock.withLock {
            builds += 1
            return results.count > 1 ? results.removeFirst() : results[0]
        }
    }
}

/// Takes a while and, like a compiler, stops when its task is cancelled.
actor SlowBuilder: HostBuilder {
    nonisolated let summary = "slow"
    private(set) var started = 0, cancelled = 0
    func build() async -> CommandResult {
        started += 1
        do { try await Task.sleep(for: .milliseconds(300)) } catch {
            cancelled += 1
            return CommandResult(status: 130, output: "Cancelled")
        }
        return CommandResult(status: 0, output: "")
    }
}

actor FakeHost: PreviewHost {
    let directory: URL
    private(set) var launches: [Date?] = []
    init(directory: URL) { self.directory = directory }
    func stateDirectory() -> URL { directory }
    func relaunch(reloadStartedAt: Date?) -> Int32? { launches.append(reloadStartedAt); return Int32(100 + launches.count) }
    func stop() {}
}

@Suite(.serialized)
struct WatcherTests {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("uilens-watch-\(UUID().uuidString)")
    var statusFile: URL { directory.appendingPathComponent(ReloadFiles.status) }
    func status() throws -> ReloadStatus { try JSONDecoder().decode(ReloadStatus.self, from: Data(contentsOf: statusFile)) }

    func waitFor(_ condition: () async throws -> Bool) async throws {
        for _ in 0..<100 { if try await condition() { return }; try await Task.sleep(for: .milliseconds(20)) }
        Issue.record("timed out")
    }

    @Test func failedBuildKeepsTheHostAndRecovers() async throws {
        let ok = CommandResult(status: 0, output: "", millis: 1200)
        let broken = CommandResult(status: 1, output: "/r/Src/A.swift:3:7: error: expected '}'\n", millis: 300)
        let builder = FakeBuilder([ok, broken, ok])
        let host = FakeHost(directory: directory)
        let watcher = ReloadWatcher(filter: PathFilter(roots: ["/r/Src"]), builder: builder, host: host, debounce: 0.05, log: { _ in })

        await watcher.start()
        #expect(try status().phase == .succeeded)
        #expect(try status().firstBuildMillis == 1200)
        #expect(await host.launches.count == 1)

        await watcher.filesChanged(["/r/Src/A.swift", "/r/Other/B.swift"])
        try await waitFor { try status().generation == 2 }
        let failed = try status()
        #expect(failed.phase == .failed)
        #expect(failed.diagnostics.first?.line == 3)
        #expect(failed.changed == ["/r/Src/A.swift"], "paths outside the allowlist are dropped")
        #expect(await host.launches.count == 1, "a failed build leaves the running host alone")

        let saved = Date()
        await watcher.filesChanged(["/r/Src/A.swift"], at: saved)
        try await waitFor { try status().generation == 3 }
        #expect(try status().phase == .succeeded)
        #expect(try status().diagnostics.isEmpty)
        let launches = await host.launches
        #expect(launches.count == 2)
        #expect(launches.last??.timeIntervalSince1970 == saved.timeIntervalSince1970, "the host gets the time of the first save")

        let timings = try String(contentsOf: directory.appendingPathComponent(ReloadFiles.timings), encoding: .utf8)
        #expect(timings.contains("first-build") && timings.contains("\"build\""))
        await watcher.stop()
    }

    @Test func stoppedDuringTheFirstBuildItStaysStopped() async throws {
        let builder = SlowBuilder(), host = FakeHost(directory: directory)
        let watcher = ReloadWatcher(filter: PathFilter(roots: ["/r"]), builder: builder, host: host, debounce: 0.02, log: { _ in })
        let first = Task { await watcher.start() }
        try await waitFor { await builder.started == 1 }
        await watcher.stop()
        await first.value
        #expect(await builder.cancelled == 1)
        try JSONEncoder().encode(ReloadControl(reloadRequests: 1)).write(to: directory.appendingPathComponent(ReloadFiles.control))
        try await Task.sleep(for: .milliseconds(900))
        #expect(await builder.started == 1, "it still looks for requests")
    }

    @Test func aSaveDuringABuildWaitsAndDoesNotStopIt() async throws {
        let builder = SlowBuilder(), host = FakeHost(directory: directory)
        let watcher = ReloadWatcher(filter: PathFilter(roots: ["/r"]), builder: builder, host: host, debounce: 0.02, log: { _ in })
        let first = Task { await watcher.start() }
        try await waitFor { await builder.started == 1 }
        await watcher.filesChanged(["/r/A.swift"])
        try await Task.sleep(for: .milliseconds(100))
        #expect(await builder.started == 1, "one build at a time, the first one included")
        await first.value
        try await waitFor { await builder.started == 2 }
        await watcher.filesChanged(["/r/B.swift"])
        try await waitFor { try status().generation == 3 }
        #expect(await builder.started == 3)
        #expect(await builder.cancelled == 0)
        #expect(try status().phase == .succeeded)

        await watcher.hostChanged(pid: nil)
        #expect(try status().hostPID == nil)
        await watcher.filesChanged(["/r/C.swift"])
        try await waitFor { await builder.started == 4 }
        await watcher.stop()
        try await waitFor { await builder.cancelled == 1 }
    }

    @Test func pauseAndManualReloadComeFromTheControlFile() async throws {
        let builder = FakeBuilder([CommandResult(status: 0, output: "")])
        let host = FakeHost(directory: directory)
        let watcher = ReloadWatcher(filter: PathFilter(roots: ["/r"]), builder: builder, host: host, debounce: 0.05, log: { _ in })
        await watcher.start()
        try await Task.sleep(for: .milliseconds(500)) // the watcher's first control poll

        let control = directory.appendingPathComponent(ReloadFiles.control)
        try JSONEncoder().encode(ReloadControl(paused: true)).write(to: control)
        try await waitFor { try status().paused }
        await watcher.filesChanged(["/r/A.swift"])
        try await Task.sleep(for: .milliseconds(300))
        #expect(builder.builds == 1, "paused: the save waits")

        try JSONEncoder().encode(ReloadControl(paused: false)).write(to: control)
        try await waitFor { builder.builds == 2 }

        try JSONEncoder().encode(ReloadControl(paused: false, reloadRequests: 1)).write(to: control)
        try await waitFor { await host.launches.count == 3 }
        #expect(builder.builds == 3)
        await watcher.stop()
    }
}

struct CommandTests {
    // Twenty children at once on the concurrency pool: none may hang after it exits, and each
    // returns its own status and output.
    @Test(.timeLimit(.minutes(1))) func parallelCommandsAllFinish() async {
        let results = await withTaskGroup(of: (Int, CommandResult).self) { group in
            for i in 0..<20 { group.addTask { (i, await Command.run(["sh", "-c", "echo out-\(i); echo err-\(i) >&2; exit \(i % 3)"])) } }
            return await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
        }
        for (i, result) in results {
            #expect(result.status == Int32(i % 3))
            #expect(result.output.contains("out-\(i)") && result.output.contains("err-\(i)"))
        }
        #expect(results.count == 20)
    }

    // More commands than cores wait for a file that only another task creates: they must leave
    // that task a thread to run on.
    @Test(.timeLimit(.minutes(1))) func runningCommandsLeaveThreadsForOtherWork() async throws {
        let go = FileManager.default.temporaryDirectory.appendingPathComponent("uilens-go-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: go) }
        let count = ProcessInfo.processInfo.activeProcessorCount + 2
        let (ready, isReady) = AsyncStream.makeStream(of: Void.self)
        let script = "echo ready; i=0; while [ ! -e \"$0\" ]; do i=$((i+1)); [ $i -lt 200 ] || exit 1; sleep 0.1; done"
        let statuses = await withTaskGroup(of: Int32.self) { group in
            for _ in 0..<count {
                group.addTask { await Command.run(["sh", "-c", script, go.path], onLine: { _ in isReady.yield() }).status }
            }
            var waiting = ready.makeAsyncIterator()
            for _ in 0..<count { await waiting.next() }
            FileManager.default.createFile(atPath: go.path, contents: nil)
            return await group.reduce(into: []) { $0.append($1) }
        }
        #expect(statuses == Array(repeating: 0, count: count))
    }
}
