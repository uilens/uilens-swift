import SwiftUI
import UILensCore
import UILensProtocol
import UILensRuntime

#if os(macOS)
import AppKit
public typealias NativeView = NSView
#else
import UIKit
public typealias NativeView = UIView
#endif

/// Where the profiler shows a story. The preview host gives it the real preview window, so what is
/// measured is what the person sees.
@MainActor
public protocol ProfileSurface: AnyObject {
    /// A new instance with these args and this environment; the story is not shown yet.
    func makeInstance(_ selection: UILensProtocol.Selection) throws(WireFailure) -> StoryInstance
    /// Shows the story in place of the current one.
    func mount(_ instance: StoryInstance)
    func unmount()
    /// The native view that contains the mounted story; nil while nothing is mounted.
    var hostView: NativeView? { get }
}

/// Measures one story at a time inside this process. Public Apple API only.
@MainActor
public final class StoryProfiler {
    let surface: any ProfileSurface
    let context: ProfileContext
    private let system: any ProfileSystem
    private static var shown: Set<StoryId> = []
    private static var isRunning = false

    public convenience init(surface: any ProfileSurface, context: ProfileContext) {
        self.init(surface: surface, context: context, system: LiveSystem())
    }

    init(surface: any ProfileSurface, context: ProfileContext, system: any ProfileSystem) {
        (self.surface, self.context, self.system) = (surface, context, system)
    }

    /// The preview host says that it showed a story outside a profile, so that a later profile does
    /// not call its first iteration cold.
    public static func noteShown(_ story: StoryId) { shown.insert(story) }

    /// Runs until done, cancelled (by cancelling the task) or timed out, and always reports what was
    /// collected. Throws only when the run could not start. The surface is left without a story.
    ///
    /// Neither cancelling nor the timeout can interrupt a story that blocks the main thread; the run
    /// ends as soon as the story gives it back.
    public func run(_ request: ProfileRequest, progress: @escaping @MainActor (_ completed: Int, _ total: Int) -> Void) async throws(WireFailure) -> ProfileReport {
        if let problem = request.problem { throw WireFailure(.malformed, problem) }
        // Per process, not per profiler: two runs share the main thread and every process counter.
        guard !Self.isRunning else { throw WireFailure(.busy, "Another profile is running in this preview host") }
        Self.isRunning = true
        defer { Self.isRunning = false }

        // Something already mounted is most likely this very story, selected before it is profiled.
        let isCold = !Self.shown.contains(request.selection.story) && surface.hostView == nil
        let startedAt = Date()
        let run = ProfileRun(request, surface: surface, system: system, isCold: isCold, progress: progress)
        let (outcome, problem) = try await run.execute()
        return ProfileReport(outcome: outcome, problem: problem, startedAt: startedAt, durationMillis: run.durationMillis,
                             request: request, context: context, series: run.series, spans: run.spans)
    }
}
