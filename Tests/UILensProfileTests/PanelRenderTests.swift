#if os(macOS)
import AppKit
import SwiftUI
import Testing
import UILensCore
import UILensProfile
import UILensProtocol
import UILensRuntime
@testable import UILensManager

private struct CardStories: UILensStoriesType {
    static let title = "Design System/Card"
    static var stories: [Story] {
        Story("Default") { s in
            let title = s.arg("title", "Hello"), on = s.arg("selected", false)
            return swiftUI { Text(on.value ? title.value : "") }
        }
    }
}

/// Draws every state of the panel in both appearances and checks that something was drawn. With
/// `UILENS_PANEL_RENDERS=<dir>` the pictures are kept, for a person to look at.
@MainActor
@Suite("Profiling panel", .serialized) struct PanelRenderTests {
    enum State: String, CaseIterable, Sendable {
        case noHost = "no-host", unsupported, empty, running, completed, cancelled, timedOut = "timed-out", failed, crashed, compared, argChange = "arg-change", hostile, atLimits = "at-limits"
    }

    func model(_ state: State) async throws -> ProfilingModel {
        let story = Selection(story: Fixture.story)
        func ended(_ steps: [ScriptedClient.Step], readiness: ProfilingReadiness = .ready(Fixture.process)) async -> (ScriptedClient, ProfilingModel) {
            let client = ScriptedClient(steps, readiness: readiness), model = ProfilingModel(client: client)
            await model.refresh()
            model.start(story, args: [])
            if !steps.isEmpty { await model.finished() }
            return (client, model)
        }
        switch state {
        case .noHost, .unsupported:
            let readiness = state == .noHost ? ProfilingReadiness.noHost : .unsupported("Kit Preview was built with UILens 0.0.9, which cannot profile")
            let model = ProfilingModel(client: ScriptedClient([], readiness: readiness))
            await model.refresh()
            return model
        case .empty, .argChange:
            let model = ProfilingModel(client: ScriptedClient([]))
            await model.refresh()
            if state == .argChange { (model.setup.kind, model.setup.iterations, model.problem) = (.argChange, 0, "Iterations must be 1 to 10000, not 0") }
            return model
        case .running:
            let model = ProfilingModel(client: ScriptedClient([.progress(9, 23), .untilCancelled]))
            await model.refresh()
            model.start(story, args: [])
            while model.phase != .running(completed: 9, total: 23) { try await Task.sleep(for: .milliseconds(5)) }
            return model
        case .hostile, .atLimits:
            // Whatever numbers and repeats a host sends, the desktop must survive drawing them.
            func series(_ title: String, _ unit: MetricUnit) -> MetricSeries {
                MetricSeries(metric: Fixture.mount, title: title, unit: unit, definition: "", availability: .measured, samples: (state == .hostile ? [(Int.min, -1e308), (.max, 1e308), (0, 1), (0, 1)] : [(0, -1e15), (1_000_000_000, 1e15), (5, 5e-324), (5, 5e-324)]).map {
                    ProfileSample(iteration: $0.0, temperature: .warm, warmup: false, value: $0.1)
                })
            }
            var report = Fixture.report([series("First", .milliseconds), series("Second", .bytes)], spans: [ProfileSpan(name: "", iteration: .min, startMillis: -1e308, durationMillis: 1e308)])
            report.startedAt = Date(timeIntervalSince1970: 1e300)
            let model = await ended([.progress(.max, .min), .report(report)]).1
            model.useAsBaseline()
            return model
        case .completed: return await ended([.report(Fixture.full())]).1
        case .cancelled: return await ended([.report(Fixture.full(.cancelled))]).1
        case .timedOut: return await ended([.report(Fixture.full(.timedOut))]).1
        case .failed: return await ended([.fail(WireFailure(.storyFailed, "Notice.xib has no view for the outlet \"title\""))]).1
        case .crashed:
            let (client, model) = await ended([.report(Fixture.full())])
            client.set([.fail(WireFailure(.disconnected, "Kit Preview quit with signal 11"))], readiness: .noHost)
            model.start(story, args: [])
            await model.finished()
            return model
        case .compared:
            let (client, model) = await ended([.report(Fixture.full(label: "before"))])
            model.useAsBaseline()
            var next = Fixture.full(factor: 1.4)
            next.context.process.configuration = .optimized
            next.context.toolchain = "Swift 6.4"
            client.set([.report(next)])
            model.start(story, args: [])
            await model.finished()
            let folder = try TemporaryFolder(), file = folder.url.appendingPathComponent("budgets.json")
            try Data(#"""
            {"schemaVersion": 1, "budgets": [{"title": "Design System", "metric": "mount", "statistic": "p95", "limit": 10},
             {"title": "Design System", "metric": "fps", "statistic": "p50", "limit": 60}, {"title": "Design System", "metric": "gpu", "statistic": "p95", "limit": 4}]}
            """#.utf8).write(to: file)
            model.loadBudgets(file)
            return model
        }
    }

    @Test(arguments: State.allCases, [ColorScheme.light, .dark]) func draws(_ state: State, _ scheme: ColorScheme) async throws {
        let model = try await model(state)
        let manager = ManagerState(registry: StoryRegistry([CardStories.self]))
        manager.profiling = model
        manager.sideTab = .profiling
        let size = CGSize(width: 300, height: [.completed, .cancelled, .timedOut, .crashed].contains(state) ? 1120 : state == .compared ? 1500 : 620)
        let host = NSHostingView(rootView: SideTabsView(state: manager, tests: EmptyView()).background(ManagerColors.editor))
        // Never ordered in, so it takes no focus and shows nothing.
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.contentView = host
        host.frame = CGRect(origin: .zero, size: size)
        for _ in 0..<6 { try await Task.sleep(for: .milliseconds(20)); host.layoutSubtreeIfNeeded() }
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        var colors: Set<UInt32> = []
        for y in stride(from: 0, to: rep.pixelsHigh, by: 7) {
            for x in stride(from: 0, to: rep.pixelsWide, by: 7) {
                if let c = rep.colorAt(x: x, y: y) { colors.insert(UInt32(c.redComponent * 255) << 16 | UInt32(c.greenComponent * 255) << 8 | UInt32(c.blueComponent * 255)) }
            }
        }
        #expect(colors.count > 8, "the panel is not blank")
        if let folder = ProcessInfo.processInfo.environment["UILENS_PANEL_RENDERS"], folder.hasPrefix("/") {
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(state.rawValue)-\(scheme == .dark ? "dark" : "light").png"))
        }
        window.contentView = nil
    }
}
#endif
