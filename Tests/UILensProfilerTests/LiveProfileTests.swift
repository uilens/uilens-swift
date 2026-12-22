import SwiftUI
import Testing
import UILensCore
import UILensProfiler
import UILensProfilerFixtures
import UILensProtocol

#if os(macOS)
@MainActor private var hasDisplay: Bool { NSScreen.main != nil }
private let native = "app-kit"
#else
@MainActor private var hasDisplay: Bool { true }
private let native = "uikit"
#endif

extension ProfilerTests {
/// Real stories in a real window. Assertions are lower bounds and orderings only: how fast this
/// machine is today proves nothing. Values that need display refreshes are checked whenever the
/// window server says that the window is visible.
@MainActor
@Suite("Runs in a window", .enabled("Needs a display") { await hasDisplay })
final class LiveProfileTests {
    let surface = FixtureSurface()
    private var isVisible = false

    func run(_ story: String, _ scenario: ProfileScenario = .mount, warmup: Int = 1, iterations: Int = 3, args: [String: ArgValue] = [:],
             timeoutMillis: Int = 60_000, progress: @escaping @MainActor (Int, Int) -> Void = { _, _ in }) async throws -> ProfileReport {
        let window = await openFixtureWindow(showing: surface.container)
        #if os(macOS)
        defer { window.close() }
        isVisible = window.occlusionState.contains(.visible)
        #else
        defer { window.isHidden = true }
        isVisible = true
        #endif
        let request = ProfileRequest(selection: Selection(story: try StoryId("fixtures/\(story)"), args: args), scenario: scenario,
                                     warmup: warmup, iterations: iterations, timeoutMillis: timeoutMillis)
        return try await StoryProfiler(surface: surface, context: ProfileContext(process: .current(title: "Test"))).run(request, progress: progress)
    }

    func expectMountOrder(_ report: ProfileReport, iterations: Int) {
        #expect(report.outcome == .completed, "\(report.problem ?? "")")
        let layout = report[.mountLayout].measured, commit = report[.mountCommit].measured, ready = report[.mountReady].measured
        #expect(layout.count == iterations && commit.count == iterations && ready.count == iterations)
        for i in layout.indices where i < commit.count && i < ready.count { #expect(layout[i] > 0 && layout[i] <= commit[i] && commit[i] <= ready[i]) }
        let frame = report[.mountFrame].measured
        if isVisible { #expect(frame.count == iterations) }
        for (frame, commit) in zip(frame, commit) { #expect(frame >= commit) }
        #expect(report[.mountTeardown].measured.count == iterations)
        #expect(report[.processFootprint].measured.allSatisfy { $0 > 1_000_000 })
        #expect(zip(report[.processFootprintPeak].measured, report[.processFootprint].measured).allSatisfy { $0 >= $1 })
    }

    @Test(arguments: ["swift-ui--fast", "\(native)--fast"]) func fastComponent(story: String) async throws {
        let report = try await run(story)
        expectMountOrder(report, iterations: 3)
        #if os(macOS)
        #expect(report[.layoutPasses].measured.count == 3 && report[.layoutPasses].measured.allSatisfy { $0 >= 1 })
        #else
        #expect(!report[.layoutPasses].availability.hasValues)
        #endif
        if story == "swift-ui--fast" { #expect(report[.bodyEvaluations].measured.allSatisfy { $0 >= 1 }) }
        #expect(surface.hostView == nil && surface.container.subviews.isEmpty)
    }

    @Test(arguments: ["swift-ui--expensive-layout", "\(native)--expensive-layout"]) func expensiveLayout(story: String) async throws {
        let report = try await run(story)
        expectMountOrder(report, iterations: 3)
        // The fixture burns 20 ms in its layout, also when that is the layout of a native subview.
        #expect(report[.mountLayout].measured.allSatisfy { $0 >= 20 }, "layout \(report[.mountLayout].measured) commit \(report[.mountCommit].measured) busy \(report[.mainBusy].measured)")
        #expect(report[.mainBusy].measured.allSatisfy { $0 >= 20 })
    }

    @Test(arguments: [("swift-ui--slow-interaction", "block"), ("\(native)--fast", "block")]) func slowInteraction(story: String, name: String) async throws {
        let report = try await run(story, .interaction(name: name), warmup: 0, iterations: 2)
        #expect(report.outcome == .completed)
        for id in [MetricId.updateHandler, .updateLayout, .updateCommit, .mainLongestTurn] { #expect(report[id].measured.count == 2 && report[id].measured.allSatisfy { $0 >= 200 }, "\(id)") }
        #expect(report[.processCPU].measured.allSatisfy { $0 >= 100 })
        #expect(report.spans.filter { $0.durationMillis >= 200 }.count == 2)
    }

    @Test func argChangeEvaluatesTheBody() async throws {
        let report = try await run("swift-ui--fast", .argChange(arg: "title", values: [.text("A"), .text("B")]))
        #expect(report.outcome == .completed)
        // Proof that the measured commit is the one that carries the change: the body ran before it.
        #expect(report[.bodyEvaluations].measured == [1, 1, 1])
        #expect(zip(report[.updateHandler].measured, report[.updateLayout].measured).allSatisfy { $0 <= $1 })
        #expect(zip(report[.updateLayout].measured, report[.updateCommit].measured).allSatisfy { $0 <= $1 })
    }

    @Test func animationHasFrames() async throws {
        let report = try await run("swift-ui--animation", .interaction(name: "move"), warmup: 0, iterations: 2)
        #expect(report.outcome == .completed)
        guard isVisible else { return }
        try #require(report[.frameInterval].availability.hasValues)
        #expect(report[.frameInterval].measured.count > 10)
        #expect(report[.frameInterval].measured.allSatisfy { $0 > 0 })
        // The watched time is 400 ms, so its intervals add up to at least that.
        #expect(report[.frameInterval].measured.reduce(0, +) >= 800)
    }

    @Test func blockedFramesAreDropped() async throws {
        let report = try await run("swift-ui--janky", .observe(durationMillis: 1100), warmup: 0, iterations: 1, args: ["stall": .decimal(100)])
        #expect(report.outcome == .completed)
        guard isVisible else { return }
        try #require(report[.frameInterval].availability.hasValues)
        #expect(report[.framesDropped].measured[0] >= 2)
        #expect(report[.frameHitch].measured[0] >= 50)
        #expect(report[.frameInterval].measured.max()! >= 100)
        #expect(report.spans.contains { $0.durationMillis >= 100 })
    }

    @Test func repeatedMountsLeaveNothingBehind() async throws {
        let report = try await run("\(native)--fast", warmup: 0, iterations: 60)
        expectMountOrder(report, iterations: 60)
        #expect(surface.container.subviews.isEmpty)
    }

    @Test func cancelledInTheMiddle() async throws {
        var task: Task<ProfileReport, any Error>?
        task = Task { try await run("swift-ui--fast", iterations: 10_000) { done, _ in if done >= 2 { task?.cancel() } } }
        let report = try await #require(task).value
        #expect(report.outcome == .cancelled)
        #expect(report[.mountCommit].samples.count >= 2 && report[.mountCommit].samples.count < 10_000)
        #expect(surface.hostView == nil)
    }

    @Test func timedOutInTheMiddle() async throws {
        let report = try await run("swift-ui--fast", iterations: 10_000, timeoutMillis: 500)
        #expect(report.outcome == .timedOut && !report[.mountCreate].samples.isEmpty && report.durationMillis >= 500)
    }

    #if os(macOS)
    @Test func aViewThatCannotLoadIsNotMeasured() async throws {
        let report = try await run("app-kit--missing-nib")
        #expect(report.outcome == .failed && report.problem?.contains("Nowhere.nib") == true)
        #expect(report.series.allSatisfy { $0.samples.isEmpty })
    }

    @Test func aHiddenWindowHasNoFrames() async throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = surface.container
        let request = ProfileRequest(selection: Selection(story: try StoryId("fixtures/swift-ui--fast")), warmup: 0, iterations: 2)
        let report = try await StoryProfiler(surface: surface, context: ProfileContext(process: .current(title: "Test"))).run(request) { _, _ in }
        #expect(report.outcome == .completed)
        #expect(report[.mountFrame].availability.reason?.contains("hidden or covered") == true)
        #expect(report[.mountFrame].samples.isEmpty)
    }
    #endif
}
}
