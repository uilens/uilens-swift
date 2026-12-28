import SwiftUI
import UILensCore
@testable import UILensProfiler
import UILensProtocol
import UILensRuntime

/// A clock that moves only when the script says so, with a display that refreshes every 1/128 s.
/// All times are binary fractions, so expected values are exact.
@MainActor
final class ScriptedSystem: ProfileSystem {
    static let refresh = 1.0 / 128, layout = 1.0 / 1024, commit = 1.0 / 512, turn = 1.0 / 2048

    private(set) var now = 0.0
    var onLayout: ((Double) -> Void)?
    var onTurn: ((Double, Double) -> Void)?
    var onRefresh: (() -> Void)?
    var refreshes: [Refresh] = []
    var seesPasses = false
    private var passes = 0
    var layoutPasses: Int? {
        get { seesPasses ? passes : nil }
        set { passes = newValue ?? 0 }
    }
    private(set) var isRunning = false

    /// Called with the number of the commit or turn that is waited for, from 1.
    var beforeCommit: (Int) -> Void = { _ in }
    var losesCommits = false, isVisible = true
    var usages: ProcessUsage? = ProcessUsage(cpuSeconds: 0, footprintBytes: 1000)
    private var commits = 0

    func start() { isRunning = true }
    func stop() { isRunning = false }

    func commit(of view: @escaping () -> NativeView?, until: Double) async -> Double? {
        commits += 1
        beforeCommit(commits)
        // A real wait lets other work of the main actor in.
        await Task.yield()
        guard !Task.isCancelled else { return nil }
        guard !losesCommits, view() != nil, now + Self.commit < until else { pass(to: until); return nil }
        let start = now
        pass(to: start + Self.layout)
        onLayout?(now)
        passes += 1
        pass(to: start + Self.commit)
        return now
    }

    func turnEnd(until: Double) async -> Double? {
        commits += 1
        beforeCommit(commits)
        guard !Task.isCancelled else { return nil }
        pass(to: now + Self.turn)
        return now
    }

    func refresh(after time: Double, until: Double) async -> Double? {
        guard !Task.isCancelled else { return nil }
        if isVisible, let seen = refreshes.first(where: { $0.shown >= time }) { return seen.shown }
        // As in a real run, the window is known only from a story shown in it.
        guard commits > 0 else { pass(to: until); return nil }
        let next = (max(time, now.nextUp) / Self.refresh).rounded(.up) * Self.refresh
        guard isVisible, next <= until else { pass(to: until); return nil }
        pass(to: next)
        return next
    }

    func sleep(until: Double) async { pass(to: max(now, until)) }
    func usage() -> ProcessUsage? { usages }

    /// Time with a free main thread: every refresh gets its callback.
    func pass(to time: Double) {
        var next = ((now / Self.refresh).rounded(.down) + 1) * Self.refresh
        while next <= time {
            now = next
            refreshes.append(Refresh(shown: next, due: next + Self.refresh))
            onRefresh?()
            next += Self.refresh
        }
        now = time
    }

    /// Time in which the story keeps the main thread: refreshes go by without a callback.
    func block(_ seconds: Double) {
        let start = now
        now += seconds
        onTurn?(start, now)
    }
}

@MainActor
final class ScriptedSurface: ProfileSurface {
    let system: ScriptedSystem
    let registry: StoryRegistry
    var mountCost = 0.0, createCost = 0.0
    /// The number of the instance that is refused, from 1.
    var refuses = Int.max
    private(set) var instances: [StoryInstance] = []
    private(set) var hostView: NativeView?
    private(set) var mounts = 0
    private(set) var mountedAt: [Double] = []

    init(_ system: ScriptedSystem) {
        self.system = system
        ScriptedStories.system = system
        registry = StoryRegistry([ScriptedStories.self])
    }

    func makeInstance(_ selection: UILensProtocol.Selection) throws(WireFailure) -> StoryInstance {
        guard instances.count + 1 < refuses, let story = registry.story(selection.story) else { throw WireFailure(.unknownStory, "No such story") }
        system.block(createCost)
        let instance = StoryInstance(story, log: ActionLog(), telemetry: RenderTelemetry(), environment: selection.environment)
        _ = instance.args.load(selection.args)
        instances.append(instance)
        return instance
    }
    func mount(_ instance: StoryInstance) {
        mountedAt.append(system.now)
        system.block(mountCost)
        mounts += 1
        hostView = NativeView()
    }
    func unmount() { hostView = nil }
}

@MainActor
enum ScriptedStories: UILensStoriesType {
    static var system: ScriptedSystem!
    static var applied: [ArgValue] = []
    static let title = "Scripted"
    static var stories: [Story] {
        for name in ["Plain", "Cold", "Warmed", "Selected"] {
            Story(name) { s in
                _ = s.arg("size", 1, range: 0...10)
                return swiftUI { EmptyView() }
            }
        }
        Story("Interactive") { s in
            var calls = 0
            s.interaction("block") { s.countBody(); system.block(0.25) }
            s.interaction("animate", watch: .milliseconds(125)) { system.block(ScriptedSystem.refresh * 3) }
            s.interaction("fail third") { calls += 1; if calls == 3 { throw CocoaError(.fileNoSuchFile) } }
            return swiftUI { EmptyView() }
        }
        Story("Broken") { _ in throw CocoaError(.fileNoSuchFile) }
        Story("Elsewhere") { _ in UnsupportedContent(source: .uikitCode, platforms: [.iOS]) }
    }
}
