import Foundation
import SwiftUI
import Testing
import UILensCore
import UILensProfile
@testable import UILensProfiler
import UILensProtocol
import UILensRuntime

/// One at a time: a host process runs one profile, and the live tests share the main thread.
@MainActor
@Suite("Profiler", .serialized)
struct ProfilerTests {}

extension ProfilerTests {
@MainActor
@Suite("Runs on a scripted clock")
struct ProfileRunTests {
    let system = ScriptedSystem()
    let surface: ScriptedSurface
    init() throws {
        surface = ScriptedSurface(system)
        // Tests without a warm-up count their first iteration too, whichever test runs first.
        for story in ["plain", "interactive"] { StoryProfiler.noteShown(try StoryId("scripted--\(story)")) }
    }

    func request(_ story: String = "plain", _ scenario: ProfileScenario = .mount, warmup: Int = 1, iterations: Int = 3, timeoutMillis: Int = 60_000) throws -> ProfileRequest {
        ProfileRequest(selection: Selection(story: try StoryId("scripted--\(story)")), scenario: scenario, warmup: warmup, iterations: iterations, timeoutMillis: timeoutMillis)
    }
    func run(_ request: ProfileRequest, progress: @escaping @MainActor (Int, Int) -> Void = { _, _ in }) async throws -> ProfileReport {
        try await StoryProfiler(surface: surface, context: ProfileContext(process: .current(title: "Test")), system: system).run(request, progress: progress)
    }

    @Test func mountIntervalsHaveTheirDocumentedEnds() async throws {
        (surface.createCost, surface.mountCost) = (1.0 / 256, 1.0 / 128)
        let report = try await run(request())
        #expect(report.outcome == .completed && report.problem == nil)
        #expect(report[.mountCreate].measured == Array(repeating: 3.9063, count: 3))
        #expect(report[.mountLayout].measured == Array(repeating: 1000 * (1.0 / 128 + ScriptedSystem.layout), count: 3).map(rounded))
        #expect(report[.mountCommit].measured == Array(repeating: 1000 * (1.0 / 128 + ScriptedSystem.commit), count: 3).map(rounded))
        #expect(report[.mountReady].measured == report[.mountCommit].measured)
        #expect(report[.mountTeardown].measured == Array(repeating: 1000 * ScriptedSystem.turn, count: 3).map(rounded))
        for (frame, commit) in zip(report[.mountFrame].measured, report[.mountCommit].measured) {
            #expect(frame >= commit && frame - commit <= 1000 * ScriptedSystem.refresh)
        }
        #expect(report[.mountCommit].samples.map(\.warmup) == [true, false, false, false])
        #expect(report[.mountCommit].samples.map(\.iteration) == [0, 1, 2, 3])
        #expect(surface.mounts == 4 && surface.hostView == nil && !system.isRunning)
        #expect(Distribution(report[.mountCreate].measured)?.p95 == 3.9063)
    }

    @Test func everyMountAfterTheFirstStartsRightAfterARefresh() async throws {
        surface.mountCost = 1.0 / 300
        _ = try await run(request())
        #expect(surface.mountedAt.count == 4)
        for start in surface.mountedAt.dropFirst() { #expect(start.truncatingRemainder(dividingBy: ScriptedSystem.refresh) == 0) }
    }

    @Test func onlyTheFirstMountOfAStoryInAProcessIsCold() async throws {
        let first = try await run(request("cold"))
        #expect(first[.mountLayout].samples.map(\.temperature) == [.cold, .warm, .warm, .warm])
        let second = try await run(request("cold"))
        #expect(second[.mountLayout].samples.allSatisfy { $0.temperature == .warm })
        StoryProfiler.noteShown(try StoryId("scripted--warmed"))
        #expect(try await run(request("warmed"))[.mountLayout].samples.allSatisfy { $0.temperature == .warm })
        surface.mount(try surface.makeInstance(request("selected").selection))
        #expect(try await run(request("selected"))[.mountLayout].samples.allSatisfy { $0.temperature == .warm })
    }

    @Test func cancellingReturnsWhatWasCollected() async throws {
        let request = try request(iterations: 100)
        var task: Task<ProfileReport, any Error>?
        // Every mount iteration waits for a commit and for the end of the teardown; the fifth wait is the third iteration's mount.
        system.beforeCommit = { if $0 == 5 { task?.cancel() } }
        task = Task { try await run(request) }
        let report = try await #require(task).value
        #expect(report.outcome == .cancelled && report.problem == "Cancelled")
        #expect(report[.mountTeardown].samples.map(\.iteration) == [0, 1])
        #expect(report[.mountCreate].samples.map(\.iteration) == [0, 1, 2])
        #expect(surface.hostView == nil && !system.isRunning)
        // The profiler is free again.
        system.beforeCommit = { _ in }
        #expect(try await run(self.request()).outcome == .completed)
    }

    @Test func aTimeoutReturnsWhatWasCollected() async throws {
        surface.mountCost = 0.25
        let report = try await run(request(iterations: 100, timeoutMillis: 1000))
        #expect(report.outcome == .timedOut)
        #expect(report.problem == "Stopped after the timeout of 1000 ms")
        #expect(report[.mountTeardown].samples.count == 3)
        #expect(report.durationMillis >= 1000 && surface.hostView == nil)
    }

    @Test func aLateFinalTeardownCannotReportSuccess() async throws {
        system.beforeCommit = { [system] count in if count == 2 { system.block(0.25) } }
        let report = try await run(request(warmup: 0, iterations: 1, timeoutMillis: 100))
        #expect(report.outcome == .timedOut)
        #expect(report.durationMillis >= 100)
        #expect(report[.mountCreate].samples.count == 1)
        #expect(surface.hostView == nil && !system.isRunning)
    }

    @Test func aStoryThatBlocksPastTheTimeoutEndsWhenItReturns() async throws {
        let report = try await run(request("interactive", .interaction(name: "block"), timeoutMillis: 100))
        #expect(report.outcome == .timedOut)
        #expect(report[.updateHandler].samples.map(\.value) == [250])
        #expect(report[.updateCommit].availability == .unavailable("The run ended before this was observed"))
    }

    @Test func missingEventsAreStatedNotZero() async throws {
        system.losesCommits = true
        let commits = try await run(request(iterations: 1))
        #expect(commits.outcome == .completed)
        for id in [MetricId.mountLayout, .mountCommit, .mountFrame, .mountReady] {
            #expect(commits[id].samples.isEmpty)
            #expect(commits[id].availability.reason?.contains("not laid out within 2 s") == true)
        }
        #expect(commits[.mountCreate].availability == .measured)

        system.losesCommits = false
        system.isVisible = false
        let start = system.now
        let refreshes = try await run(request(iterations: 20))
        #expect(refreshes[.mountFrame].availability.reason?.contains("hidden or covered") == true)
        #expect(refreshes[.mountCommit].samples.count == 21)
        // The wait is given up once, not in every iteration.
        #expect(system.now - start < 3)
        let hidden = try await run(request(.observe(durationMillis: 500), iterations: 2))
        #expect(hidden.outcome == .completed && !hidden[.frameInterval].availability.hasValues)
        #expect(hidden[.mainStalls].measured == [0, 0])

        system.usages = nil
        #expect(!(try await run(request(iterations: 1)))[.processCPU].availability.hasValues)
    }

    func request(_ scenario: ProfileScenario, iterations: Int) throws -> ProfileRequest { try request("plain", scenario, iterations: iterations) }

    @Test func aFailingInteractionEndsTheRunWithItsReason() async throws {
        let report = try await run(request("interactive", .interaction(name: "fail third"), warmup: 0, iterations: 5))
        #expect(report.outcome == .failed)
        #expect(report.problem?.hasPrefix("The interaction \"fail third\" failed: ") == true)
        #expect(report[.updateCommit].samples.count == 2)
        #expect(surface.hostView == nil)
    }

    @Test func aStoryThatCannotStartIsRefused() async throws {
        await #expect(throws: WireFailure.self) { try await run(request("broken")) }
        await #expect(throws: WireFailure(.unsupported, "UIKit stories run on iOS, not in this preview host")) { try await run(request("elsewhere")) }
        await #expect(throws: WireFailure(.unknownStory, "No such story")) { try await run(request("gone")) }
        await #expect(throws: WireFailure(.malformed, "Iterations must be 1 to 10000, not 0")) { try await run(request(iterations: 0)) }
        // Later it is an outcome, because there is something to report.
        surface.refuses = surface.instances.count + 3
        let report = try await run(request())
        #expect(report.outcome == .failed && report.problem == "No such story")
        #expect(report[.mountTeardown].samples.count >= 1)
    }

    @Test func argsAreCheckedBeforeTheyAreMeasured() async throws {
        await #expect(throws: WireFailure(.unsupported, "The story has no arg \"colour\". It has: size")) {
            try await run(request("plain", .argChange(arg: "colour", values: [.integer(1), .integer(2)])))
        }
        await #expect(throws: WireFailure(.unsupported, "size: 42 is outside 0…10")) {
            try await run(request("plain", .argChange(arg: "size", values: [.integer(1), .integer(42)])))
        }
        await #expect(throws: WireFailure(.unsupported, "The story declares no interaction \"tap\". It declares: block, animate, fail third")) {
            try await run(request("interactive", .interaction(name: "tap")))
        }
        #expect(surface.mounts == 0)
    }

    @Test func everyArgIterationIsAChange() async throws {
        // The story starts at 1, which is also the first value.
        var seen: [ArgValue?] = []
        system.beforeCommit = { [surface] _ in seen.append(surface.instances.last?.args["size"]?.current) }
        let report = try await run(request("plain", .argChange(arg: "size", values: [.integer(1), .integer(3), .integer(3), .integer(7)]), warmup: 0, iterations: 5))
        #expect(seen == [1, 3, 7, 1, 3, 7].map { .integer($0) })
        #expect(report[.updateCommit].measured == Array(repeating: rounded(1000 * ScriptedSystem.commit), count: 5))
        #expect(report[.updateHandler].measured == Array(repeating: 0, count: 5))
        #expect(surface.mounts == 1)
    }

    @Test func aBlockingInteractionIsAStall() async throws {
        let report = try await run(request("interactive", .interaction(name: "block"), warmup: 0, iterations: 2))
        #expect(report[.updateHandler].measured == [250, 250])
        #expect(report[.mainLongestTurn].measured == [250, 250])
        #expect(report[.mainBusy].measured == [250, 250])
        #expect(report[.mainStalls].measured == [1, 1])
        #expect(report.spans.map(\.iteration) == [0, 1])
        #expect(report.spans.allSatisfy { $0.name == "main-thread stall" && $0.durationMillis == 250 })
        #expect(report.spans[0].startMillis < report.spans[1].startMillis)
        #expect(report[.bodyEvaluations].measured == [1, 1])
        #expect(report[.frameInterval].availability.reason?.contains("declares no time to watch") == true)
    }

    @Test func framesOfAnIdleStoryAreEven() async throws {
        let report = try await run(request(.observe(durationMillis: 125), iterations: 2))
        #expect(report[.frameInterval].samples.count == 3 * 16)
        #expect(report[.frameInterval].samples.allSatisfy { $0.value == 7.8125 })
        #expect(report[.frameRate].measured == [128, 128])
        #expect(report[.framesDropped].measured == [0, 0])
        #expect(report[.frameHitch].measured == [0, 0])
    }

    @Test func blockedRefreshesAreDroppedFrames() async throws {
        let report = try await run(request("interactive", .interaction(name: "animate"), warmup: 0, iterations: 2))
        // Three refreshes go by while the handler runs; the callback comes with the fourth.
        #expect(report[.framesDropped].measured == [3, 3])
        #expect(report[.frameHitch].measured == [3 * 7.8125, 3 * 7.8125].map(rounded))
        #expect(report[.frameInterval].measured.max() == 4 * 7.8125)
        #expect(report[.updateHandler].measured == [23.4375, 23.4375])
    }

    @Test func memoryPeakIsTheHighestSample() async throws {
        system.beforeCommit = { [system] n in
            // The refresh after the mount's commit sees the peak; it is gone at the end.
            system.usages = ProcessUsage(cpuSeconds: Double(n) / 1000, footprintBytes: n.isMultiple(of: 2) ? 1200 : 5000)
        }
        let report = try await run(request(warmup: 0, iterations: 1))
        #expect(report[.processFootprintPeak].measured == [5000])
        #expect(report[.processFootprint].measured == [1200])
        #expect(report[.processFootprintDelta].measured == [200])
        #expect(report[.processCPU].measured == [2])
    }

    @Test func whatNobodyCanSeeIsUnsupported() async throws {
        let report = try await run(request())
        #expect(report[.displayPasses].availability.reason?.contains("no public API") == true)
        #expect(report[.layoutPasses].availability.reason?.contains("only macOS") == true)
        #expect(report[.bodyEvaluations].availability.reason?.contains("countBody()") == true)
        system.seesPasses = true
        #expect(try await run(request())[.layoutPasses].measured == [1, 1, 1])
    }

    @Test func oneRunAtATime() async throws {
        var second: Task<ProfileReport, any Error>?
        system.beforeCommit = { [self] _ in if second == nil { second = Task { try await run(request()) } } }
        #expect(try await run(request(iterations: 50)).outcome == .completed)
        await #expect(throws: WireFailure(.busy, "Another profile is running in this preview host")) { try await #require(second).value }
    }

    @Test func progressIsBoundedAndEndsAtTheTotal() async throws {
        var calls: [Int] = []
        _ = try await run(request(iterations: 499)) { done, total in #expect(total == 500); calls.append(done) }
        #expect(calls.last == 500 && calls == calls.sorted() && calls.count < 100)
    }

    @Test func aReportFitsOneFrame() async throws {
        let report = try await run(request(warmup: 0, iterations: ProfileRequest.maxIterations, timeoutMillis: 3_600_000))
        #expect(report.outcome == .failed)
        #expect(report.problem?.contains("a report holds 120000 samples") == true)
        let samples = report.series.map(\.samples.count).reduce(0, +)
        #expect(samples >= ProfileReport.maxSamples && samples < ProfileReport.maxSamples + 100)
        _ = try WireFormat.encode(Envelope(id: 1, message: .profileEvent(.finished(report))))
    }

    /// Its frames alone are more than a report holds.
    @Test func oneLongObservationKeepsWhatFits() async throws {
        let report = try await run(request("plain", .observe(durationMillis: 1_000_000), warmup: 0, iterations: 1, timeoutMillis: 3_600_000))
        #expect(report.outcome == .failed)
        #expect(report.problem?.contains("a report holds 120000 samples") == true)
        #expect(report[.frameInterval].samples.count == ProfileReport.maxSamples)
        _ = try WireFormat.encode(Envelope(id: 1, message: .profileEvent(.finished(report))))
    }

    @Test func everyMetricIsDocumented() throws {
        let doc = try String(contentsOf: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../docs/profiling.md"), encoding: .utf8)
        for metric in Metric.mount + Metric.update + Metric.frames + Metric.always { #expect(doc.contains("`\(metric.id)`"), "\(metric.id)") }
    }
}
}

func rounded(_ value: Double) -> Double { (value * 10_000).rounded() / 10_000 }

extension ProfileReport {
    subscript(_ id: MetricId) -> MetricSeries { series.first { $0.metric == id }! }
}
