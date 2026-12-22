#if os(macOS)
import AppKit
import QuartzCore
import SwiftUI
import UILensCore
import UILensProfilerFixtures
import UILensProfiler
import UILensProtocol
import UILensRuntime

/// The same mounts with the profiler off and on. Both sides are timed by the same outside
/// stopwatch: a surface that notes when the story was shown and when its layout passes ended, by
/// means the profiler has no part in. Rounds alternate, so that drift of the machine hits both.
@MainActor
func overhead(iterations: Int, on surface: FixtureSurface) async throws {
    guard surface.container.window?.occlusionState.contains(.visible) == true else {
        fail("The window cannot be seen, so there are no display refreshes to pace the mounts by. Unlock the screen and try again")
    }
    print("round,mode,story,iteration,mount_to_layout_ms,cpu_ms")
    let stories = ["fixtures/swift-ui--fast", "fixtures/swift-ui--expensive-layout", "fixtures/app-kit--fast"]
    for story in stories {
        let selection = Selection(story: try StoryId(story))
        // Fonts and caches of the first mounts belong to neither side.
        _ = try await Stopwatch(surface).plain(selection, iterations: 10)
        for round in 0..<4 {
            for mode in round.isMultiple(of: 2) ? ["off", "on"] : ["on", "off"] {
                let watch = Stopwatch(surface)
                let cpu: Double
                if mode == "off" {
                    cpu = try await watch.plain(selection, iterations: iterations)
                } else {
                    let before = cpuMillis()
                    let report = try await StoryProfiler(surface: watch, context: ProfileContext(process: .current(title: "Profiler harness")))
                        .run(ProfileRequest(selection: selection, warmup: 0, iterations: iterations)) { _, _ in }
                    guard report.outcome == .completed else { fail("\(report.outcome): \(report.problem ?? "")") }
                    cpu = cpuMillis() - before
                }
                for (i, value) in watch.layouts.enumerated() {
                    print("\(round),\(mode),\(story),\(i),\(String(format: "%.4f", value)),\(String(format: "%.4f", cpu / Double(iterations)))")
                }
            }
        }
    }
}

private func cpuMillis() -> Double {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    func millis(_ t: timeval) -> Double { Double(t.tv_sec) * 1000 + Double(t.tv_usec) / 1000 }
    return millis(usage.ru_utime) + millis(usage.ru_stime)
}

@MainActor
private final class Stopwatch: ProfileSurface {
    let surface: FixtureSurface
    private(set) var layouts: [Double] = []
    private var start = 0.0
    init(_ surface: FixtureSurface) { self.surface = surface }

    func makeInstance(_ selection: Selection) throws(WireFailure) -> StoryInstance { try surface.makeInstance(selection) }
    func mount(_ instance: StoryInstance) {
        start = CACurrentMediaTime()
        // The story's own view tells when it was laid out, the same way with and without a profiler.
        surface.container.show(StoryHostView(instance: instance).fixedSize().onGeometryChange(for: CGSize.self) { $0.size } action: { [self] _ in
            layouts.append((CACurrentMediaTime() - start) * 1000)
        })
    }
    func unmount() { surface.container.clear() }
    var hostView: NativeView? { surface.container }

    /// Mounts in the same phase of the display as the profiler: shown and removed right after a
    /// refresh. Otherwise the wait for AppKit's display cycle would differ and hide everything else.
    func plain(_ selection: Selection, iterations: Int) async throws -> Double {
        let before = cpuMillis()
        for _ in 0..<iterations {
            let seen = layouts.count
            await NextRefresh.wait(on: surface.container)
            mount(try makeInstance(selection))
            repeat { await NextRefresh.wait(on: surface.container) } while layouts.count == seen
            unmount()
        }
        return cpuMillis() - before
    }
}

/// One display refresh, with a link that lives only until then, so that none runs during a mount.
@MainActor
private final class NextRefresh: NSObject {
    private var continuation: CheckedContinuation<Void, Never>?

    static func wait(on view: NSView) async {
        let next = NextRefresh()
        await withCheckedContinuation { continuation in
            next.continuation = continuation
            view.displayLink(target: next, selector: #selector(tick)).add(to: .main, forMode: .common)
        }
    }

    @objc private func tick(_ link: CADisplayLink) {
        link.invalidate()
        continuation?.resume()
        continuation = nil
    }
}
#endif
