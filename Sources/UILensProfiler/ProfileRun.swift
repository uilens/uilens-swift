import UILensCore
import UILensProtocol
import UILensRuntime
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// One run from the first instance to the last teardown.
@MainActor
final class ProfileRun {
    /// Three refreshes at 60 Hz: long enough that ordinary work does not count, short enough to be
    /// seen in an animation.
    nonisolated static let stallThreshold = 0.05
    /// How long to wait for a commit or refresh that should come within a few milliseconds.
    nonisolated static let eventWait = 2.0
    static let maxSpans = 5_000
    private static let progressEvery = 0.1

    /// Why the run ends early.
    private struct Stop: Error { let outcome: ProfileReport.Outcome; let problem: String }

    private let request: ProfileRequest
    private let surface: any ProfileSurface
    private let system: any ProfileSystem
    private let recorder: Recorder
    private let started: Double
    private let deadline: Double
    private let isCold: Bool
    private let progress: @MainActor (Int, Int) -> Void

    private var isMounted = false
    private var framesLost = false
    /// Until a refresh does not come, as in a hidden window.
    private var isAligned = true
    private var knowsWindow = false
    private var iterationStart = 0.0
    private var longestTurn = 0.0, busy = 0.0, stalls = 0, peak = 0.0
    private var lastProgress = -Double.infinity

    init(_ request: ProfileRequest, surface: any ProfileSurface, system: any ProfileSystem, isCold: Bool,
         progress: @escaping @MainActor (Int, Int) -> Void) {
        (self.request, self.surface, self.system, self.isCold, self.progress) = (request, surface, system, isCold, progress)
        recorder = Recorder(request.scenario)
        started = system.now
        deadline = started + Double(request.timeoutMillis) / 1000
    }

    var durationMillis: Double { (system.now - started) * 1000 }
    var series: [MetricSeries] { recorder.series() }
    var spans: [ProfileSpan] { recorder.spans }

    /// Throws only while nothing was measured yet; afterwards every end is an outcome.
    func execute() async throws(WireFailure) -> (outcome: ProfileReport.Outcome, problem: String?) {
        system.start()
        defer {
            recorder.endIteration()
            if isMounted { surface.unmount() }
            system.stop()
            (system.onLayout, system.onTurn, system.onRefresh, system.refreshes) = (nil, nil, nil, [])
        }
        system.onRefresh = { [unowned self] in samplePeak() }
        system.onTurn = { [unowned self] in turn(from: $0, to: $1) }
        recorder.missing(.displayPasses, .unsupported("Core Animation draws every layer on its own; no public API tells a container that its content was drawn"))
        do {
            switch request.scenario {
            case .mount: try await repeated(mount)
            case .argChange(let arg, let values):
                let instance = try await mounted { instance in try self.check(arg, values, in: instance) }
                try await repeated { _ in try await self.change(arg, values, in: instance) }
            case .interaction(let name):
                let instance = try await mounted { instance in _ = try self.interaction(name, in: instance) }
                try await repeated { _ in try await self.interact(name, in: instance) }
            case .observe(let millis):
                _ = try await mounted { _ in }
                try await repeated { _ in try await self.watch(from: self.system.now, seconds: Double(millis) / 1000) }
            }
            return (.completed, nil)
        } catch let stop as Stop {
            return (stop.outcome, stop.problem)
        } catch let failure as WireFailure {
            guard recorder.count > 0 else { throw failure }
            return (.failed, failure.message)
        } catch {
            return (.failed, "\(error)")
        }
    }

    // MARK: Iterations

    private func repeated(_ body: (Int) async throws -> Void) async throws {
        let total = request.warmup + request.iterations
        for iteration in 0..<total {
            try checkpoint()
            guard recorder.count < ProfileReport.maxSamples else { throw full(after: iteration) }
            await alignToDisplay()
            try checkpoint()
            recorder.beginIteration(iteration, temperature: iteration == 0 && isCold ? .cold : .warm, warmup: iteration < request.warmup)
            (longestTurn, busy, stalls, peak) = (0, 0, 0, 0)
            system.layoutPasses = 0
            iterationStart = system.now
            // The newest one stays: the next interval starts there.
            system.refreshes = system.refreshes.suffix(1)
            let before = system.usage()
            try await body(iteration)
            finish(before)
            recorder.endIteration()
            // A final callback may win the race with the timeout timer after the main thread returns.
            try checkpoint()
            if system.now >= lastProgress + Self.progressEvery || iteration + 1 == total {
                lastProgress = system.now
                progress(iteration + 1, total)
            }
        }
    }

    private func full(after iteration: Int) -> Stop {
        Stop(outcome: .failed, problem: "Stopped after \(iteration) of \(request.warmup + request.iterations) iterations: a report holds \(ProfileReport.maxSamples) samples. Run fewer or shorter iterations")
    }

    /// Every iteration starts in the same phase of the display. It takes one cause of chance out of
    /// the wait for AppKit's display cycle; how long AppKit then waits is still its own decision.
    private func alignToDisplay() async {
        // Which window it is, and whether it can be seen, shows only with the first mount.
        guard isAligned, knowsWindow else { return }
        isAligned = await system.refresh(after: system.now, until: min(deadline, system.now + 0.1)) != nil
    }

    private func finish(_ before: ProcessUsage?) {
        samplePeak()
        recorder.add(.mainLongestTurn, longestTurn * 1000)
        recorder.add(.mainBusy, busy * 1000)
        recorder.add(.mainStalls, Double(stalls))
        if let passes = system.layoutPasses {
            recorder.add(.layoutPasses, Double(passes))
        } else {
            recorder.missing(.layoutPasses, .unsupported("Seen only when the host shows the story in a view that reports them, which only macOS allows"))
        }
        if let before, let after = system.usage() {
            recorder.add(.processCPU, (after.cpuSeconds - before.cpuSeconds) * 1000)
            recorder.add(.processFootprint, after.footprintBytes)
            recorder.add(.processFootprintPeak, max(peak, before.footprintBytes))
            recorder.add(.processFootprintDelta, after.footprintBytes - before.footprintBytes)
        } else {
            [MetricId.processCPU, .processFootprint, .processFootprintPeak, .processFootprintDelta]
                .forEach { recorder.missing($0, .unavailable("The system did not answer for the counters of this process")) }
        }
    }

    private func mount(_ iteration: Int) async throws {
        recorder.begin(.mountCreate, at: system.now)
        let instance = try makeInstance()
        recorder.end(.mountCreate, at: system.now)

        let start = system.now
        for id in [MetricId.mountLayout, .mountCommit, .mountFrame, .mountReady] { recorder.begin(id, at: start) }
        system.onLayout = { [recorder] in recorder.end(.mountLayout, at: $0) }
        show(instance)
        try await present(commit: .mountCommit, frame: .mountFrame, ready: .mountReady)
        countBodies(of: instance, since: 0)

        recorder.begin(.mountTeardown, at: system.now)
        hide()
        // Not up to a commit: the layout of a window without the story is not the story's cost, and
        // the wait for it would hide the milliseconds that are.
        if let gone = await system.turnEnd(until: limit()) {
            recorder.end(.mountTeardown, at: gone)
        } else {
            try checkpoint()
            recorder.missing(.mountTeardown, .unavailable("The main thread did not get back to its run loop within \(Int(Self.eventWait)) s"))
        }
    }

    private func change(_ arg: String, _ values: [ArgValue], in instance: StoryInstance) async throws {
        let current = instance.args[arg]?.current
        // The next value of the cycle that is a change; `problem` made sure that there is one.
        let next = (0..<values.count).lazy.map { values[(self.position + $0) % values.count] }.first { $0 != current } ?? values[0]
        position = (values.firstIndex(of: next) ?? 0) + 1
        try await update(instance) { try instance.args.set(arg, next) }
    }
    private var position = 0

    private func interact(_ name: String, in instance: StoryInstance) async throws {
        let interaction = try interaction(name, in: instance)
        let start = system.now
        try await update(instance) {
            do { try interaction.perform() } catch { throw Stop(outcome: .failed, problem: "The interaction \"\(name)\" failed: \(error)") }
        }
        guard interaction.watch > .zero else {
            Metric.frames.forEach { recorder.missing($0.id, .unavailable("The interaction \"\(name)\" declares no time to watch: interaction(\"\(name)\", watch: .milliseconds(400))")) }
            return
        }
        try await watch(from: start, seconds: interaction.watch / .seconds(1))
    }

    /// An arg change or an interaction, up to the frame that shows it.
    private func update(_ instance: StoryInstance, _ perform: () throws -> Void) async throws {
        let bodies = instance.instrumentation.bodyEvaluations ?? 0
        let start = system.now
        for id in [MetricId.updateHandler, .updateLayout, .updateCommit, .updateFrame] { recorder.begin(id, at: start) }
        system.onLayout = { [recorder] in recorder.end(.updateLayout, at: $0) }
        try perform()
        recorder.end(.updateHandler, at: system.now)
        try await present(commit: .updateCommit, frame: .updateFrame, ready: nil)
        countBodies(of: instance, since: bodies)
    }

    /// Watches frames until `seconds` after `start` and the refresh that closes the last interval.
    private func watch(from start: Double, seconds: Double) async throws {
        let end = start + seconds
        if !framesLost, await system.refresh(after: end, until: min(deadline, end + Self.eventWait)) == nil {
            try checkpoint()
            framesLost = true
        }
        if framesLost {
            await system.sleep(until: min(end, deadline))
            try checkpoint()
            Metric.frames.forEach { recorder.missing($0.id, Self.noRefresh) }
        } else {
            try addFrames(system.refreshes)
        }
        if case .observe = request.scenario {
            recorder.missing(.bodyEvaluations, .unavailable("Counted in mount, arg-change and interaction runs"))
        }
    }

    private func addFrames(_ refreshes: [Refresh]) throws {
        guard let first = refreshes.first, let last = refreshes.last, refreshes.count > 1 else { return }
        // One long iteration can fill a report by itself.
        let room = ProfileReport.maxSamples - recorder.count
        guard refreshes.count <= room else {
            for (previous, next) in zip(refreshes, refreshes.dropFirst()).prefix(max(room, 0)) { recorder.add(.frameInterval, (next.shown - previous.shown) * 1000) }
            throw full(after: recorder.iteration)
        }
        var dropped = 0.0, hitch = 0.0
        for (previous, next) in zip(refreshes, refreshes.dropFirst()) {
            recorder.add(.frameInterval, (next.shown - previous.shown) * 1000)
            let late = next.shown - previous.due, refresh = previous.due - previous.shown
            if refresh > 0, late > refresh / 2 {
                dropped += (late / refresh).rounded()
                hitch += late
            }
        }
        recorder.add(.frameRate, Double(refreshes.count - 1) / (last.shown - first.shown))
        recorder.add(.framesDropped, dropped)
        recorder.add(.frameHitch, hitch * 1000)
    }

    // MARK: Steps

    private func present(commit: MetricId, frame: MetricId, ready: MetricId?) async throws {
        let committed = await system.commit(of: { [surface] in surface.hostView }, until: limit())
        knowsWindow = true
        // The first thing the main queue does after the commit is to come back here.
        if let ready, committed != nil { recorder.end(ready, at: system.now) }
        system.onLayout = nil
        try checkpoint()
        try checkLoaded()
        samplePeak()
        guard let committed else {
            [commit, frame, ready, .mountLayout, .updateLayout].compactMap { $0 }.forEach { recorder.missing($0, Self.noCommit) }
            return
        }
        recorder.end(commit, at: committed)
        guard !framesLost else { return }
        if let shown = await system.refresh(after: committed, until: limit()) {
            recorder.end(frame, at: shown)
        } else {
            try checkpoint()
            // Waiting again in every iteration would only make a hopeless run long.
            framesLost = true
            recorder.missing(frame, Self.noRefresh)
        }
    }

    private static let noCommit = Availability.unavailable("The window was not laid out within \(Int(eventWait)) s: the story is not in a window, or the main thread stayed busy")
    private static let noRefresh = Availability.unavailable("No display refresh reached the preview within \(Int(eventWait)) s: its window is hidden or covered, or the display sleeps")

    /// Mounts the story for the scenarios that work on one mounted instance; not measured.
    private func mounted(_ check: (StoryInstance) throws -> Void) async throws -> StoryInstance {
        let instance = try makeInstance()
        try check(instance)
        show(instance)
        let committed = await system.commit(of: { [surface] in surface.hostView }, until: limit())
        try checkpoint()
        try checkLoaded()
        knowsWindow = true
        // Two refreshes, so that a display link that has just started is in step.
        if let first = await system.refresh(after: committed ?? system.now, until: limit()) {
            _ = await system.refresh(after: first.nextUp, until: limit())
        } else {
            framesLost = true
            (Metric.frames.map(\.id) + [.updateFrame]).forEach { recorder.missing($0, Self.noRefresh) }
        }
        try checkpoint()
        return instance
    }

    private func makeInstance() throws -> StoryInstance {
        let instance = try surface.makeInstance(request.selection)
        if let failure = instance.failure { throw WireFailure(.storyFailed, failure) }
        if let content = instance.content as? UnsupportedContent {
            throw WireFailure(.unsupported, "\(content.source.displayName) stories run on \(content.platforms.map(\.rawValue).joined(separator: ", ")), not in this preview host")
        }
        return instance
    }

    private func show(_ instance: StoryInstance) {
        surface.mount(instance)
        isMounted = true
        StoryProfiler.noteShown(request.selection.story)
    }

    private func hide() {
        surface.unmount()
        isMounted = false
    }

    /// The native hosts show a message in place of a view they could not make; measuring that
    /// message would pass for a fast component.
    private func checkLoaded() throws {
        guard let message = surface.hostView.flatMap(loadFailure) else { return }
        recorder.discardIteration()
        throw Stop(outcome: .failed, problem: message)
    }

    private func check(_ arg: String, _ values: [ArgValue], in instance: StoryInstance) throws {
        guard let spec = instance.args[arg]?.spec else {
            throw WireFailure(.unsupported, "The story has no arg \"\(arg)\". It has: \(list(instance.args.all.map(\.spec.name)))")
        }
        do { for value in values { _ = try spec.validate(value) } } catch { throw WireFailure(.unsupported, "\(arg): \(error.reason)") }
    }

    private func interaction(_ name: String, in instance: StoryInstance) throws -> StoryInstrumentation.Interaction {
        let declared = instance.instrumentation.interactions
        guard let found = declared.first(where: { $0.name == name }) else {
            throw WireFailure(.unsupported, "The story declares no interaction \"\(name)\". It declares: \(list(declared.map(\.name)))")
        }
        return found
    }

    private func list(_ names: [String]) -> String { names.isEmpty ? "none" : names.joined(separator: ", ") }

    // MARK: Counters

    private func countBodies(of instance: StoryInstance, since before: Int) {
        if let count = instance.instrumentation.bodyEvaluations {
            recorder.add(.bodyEvaluations, Double(count - before))
        } else if instance.registered.apple.source != .swiftui {
            recorder.missing(.bodyEvaluations, .unsupported("Not a SwiftUI story"))
        } else {
            recorder.missing(.bodyEvaluations, .unavailable("SwiftUI does not report this. The story can count: call countBody() inside its SwiftUI closure"))
        }
    }

    private func samplePeak() { peak = max(peak, system.usage()?.footprintBytes ?? 0) }

    private func turn(from start: Double, to end: Double) {
        let start = max(start, iterationStart)
        let seconds = end - start
        guard seconds > 0 else { return }
        longestTurn = max(longestTurn, seconds)
        busy += seconds
        guard seconds >= Self.stallThreshold else { return }
        stalls += 1
        recorder.addSpan("main-thread stall", start: start - started, seconds: seconds)
    }

    private func limit() -> Double { min(deadline, system.now + Self.eventWait) }

    private func checkpoint() throws {
        if Task.isCancelled { throw Stop(outcome: .cancelled, problem: "Cancelled") }
        if system.now >= deadline { throw Stop(outcome: .timedOut, problem: "Stopped after the timeout of \(request.timeoutMillis) ms") }
    }
}

/// The message of the native hosts for a view they could not make, if that is what is shown.
@MainActor
private func loadFailure(in view: NativeView) -> String? {
    #if os(macOS)
    if view.accessibilityIdentifier() == "uilens.story.loadError" { return (view as? NSTextField)?.stringValue ?? "Cannot load this story" }
    #else
    if view.accessibilityIdentifier == "uilens.story.loadError" { return (view as? UILabel)?.text ?? "Cannot load this story" }
    #endif
    return view.subviews.lazy.compactMap(loadFailure).first
}
