#if os(macOS)
import AppKit
import ApplicationServices
import Testing
import UILensCore
import UILensProtocol
import UILensTransport

/// Drives a separately built preview host of the sample. `scripts/e2e-host.sh` builds it and names it
/// in the environment; a plain `swift test` skips this.
@Suite("Real preview host", .serialized, .enabled(if: ProcessInfo.processInfo.environment["UILENS_E2E_HOST"] != nil), .timeLimit(.minutes(2)))
struct HostEndToEndTests {
    let executable = URL(fileURLWithPath: ProcessInfo.processInfo.environment["UILENS_E2E_HOST"] ?? "/")
    let evidence = ProcessInfo.processInfo.environment["UILENS_E2E_EVIDENCE"].map { URL(fileURLWithPath: $0) }

    @Test func aRealHostIsSelectedChangedCapturedKilledAndStartedAgain() async throws {
        let started = ContinuousClock.now
        let channel = try await HostLauncher(toolchain: "test").launch(.executable(executable))
        report("launch to handshake", started)
        let events = Events(channel)
        #expect(Set(channel.welcome.capabilities) == [.liveArgs, .actions, .capture, .previewWindow, .profiling])

        guard case .catalog(let catalog) = try await events.next(where: { $0.type == "catalog" }) else { return }
        let index = try StoryIndex.decode(catalog.index)
        #expect(index.stories.count == 18)
        report("launch to catalog", started)

        // A SwiftUI story: args change what is drawn.
        let button = try StoryId("design-system/button--default")
        try await select(Selection(story: button, args: ["text": .text("Continue")]), channel, events)
        report("launch to first story", started)
        let before = try await capture(button, channel, "swiftui-before")
        let update = try await channel.request(.setArgs(ArgsUpdate(story: button, args: ["text": .text("A much longer title"), "variant": .enumCase("secondary"), "nope": .integer(1)], revision: 1)), timeout: .seconds(10))
        guard case .argsResult(let result) = update else { Issue.record("\(update)"); return }
        #expect(result.revision == 1)
        #expect(result.rejected.keys.sorted() == ["nope"])
        let after = try await capture(button, channel, "swiftui-after")
        #expect(after.width > before.width)

        // Twenty more, for a number worth reporting.
        var renders: [Double] = [], trips: [Double] = []
        for i in 0..<20 {
            let start = ContinuousClock.now
            if case .argsResult(let result) = try await channel.request(.setArgs(ArgsUpdate(story: button, args: ["text": .text("Title \(i)")], revision: i + 2)), timeout: .seconds(10)) {
                renders.append(result.renderMillis ?? -1)
                trips.append(start.duration(to: .now) / .milliseconds(1))
            }
        }
        print("MEASURED args: render ms \(summary(renders)); round trip ms \(summary(trips))")

        // An AppKit story in the same host.
        let pill = try StoryId("design-system/button--app-kit")
        try await select(Selection(story: pill, args: ["text": .text("Native")]), channel, events)
        _ = try await capture(pill, channel, "appkit")
        #expect(await failure(channel, .capture(button)) == .unknownStory)
        #expect(await failure(channel, .select(Selection(story: try StoryId("no/such--story")))) == .unknownStory)

        var dark = StoryEnvironment()
        dark.appearance = .dark
        #expect(try await channel.request(.setEnvironment(dark), timeout: .seconds(10)) == .ok)
        #expect(try await channel.request(.remount(pill), timeout: .seconds(10)) == .ok)

        // The window comes up without taking the keyboard from whoever has it.
        let front = await MainActor.run { NSWorkspace.shared.frontmostApplication?.processIdentifier }
        #expect(try await channel.request(.window(WindowPlacement(x: 40, y: 60, width: 420, height: 260, raise: true)), timeout: .seconds(10)) == .ok)
        try await Task.sleep(for: .milliseconds(300))
        let pid = channel.hello.process.pid
        #expect(windows(of: pid).count == 1)
        #expect(await MainActor.run { NSWorkspace.shared.frontmostApplication?.processIdentifier } == front)

        // Behind the lock screen every window reports itself as its application, so nothing can be found in it.
        let locked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
        if AXIsProcessTrusted(), !locked {
            // The sample's AppKit button does not declare itself an accessibility element.
            try await select(Selection(story: button, args: ["text": .text("Press")]), channel, events)
            try await press("Press", in: pid)
            guard case .action(let action) = try await events.next(where: { $0.type == "action" }) else { return }
            #expect(action.name == "onClick" && action.story == button)
            print("MEASURED action: received \(action.name)")
        } else {
            print("NOT RUN action: \(locked ? "the screen is locked" : "this process may not use Accessibility"), so the button was not pressed")
        }
        #expect(try await channel.request(.window(WindowPlacement(x: 0, y: 0, width: 1, height: 1, visible: false)), timeout: .seconds(10)) == .ok)
        // The window server hears of it a little later than the host answers.
        for _ in 0..<50 where !windows(of: pid).isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(windows(of: pid).isEmpty)

        // Hidden until here, so the host has to show the window itself: nothing is drawn in a hidden one.
        let measured = await MainActor.run { NSWorkspace.shared.frontmostApplication?.processIdentifier }
        var shown = 0, report: ProfileReport?
        // The profiler may not be built yet; what it says must arrive as an answer either way.
        do {
            for try await message in channel.exchange(.profile(ProfileRequest(selection: Selection(story: pill), scenario: .observe(durationMillis: 200), warmup: 0, iterations: 5))) {
                shown = max(shown, windows(of: pid).count)
                if case .profileEvent(.finished(let finished)) = message { report = finished }
            }
        } catch let error as WireFailure { #expect(error.code == .unsupported) }
        for _ in 0..<50 where !windows(of: pid).isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(windows(of: pid).isEmpty)
        #expect(await MainActor.run { NSWorkspace.shared.frontmostApplication?.processIdentifier } == measured)
        if let report {
            #expect(shown == 1)
            let frames = try #require(report.series.first { $0.metric.rawValue == "frames.interval" })
            print("profile: \(report.outcome.rawValue), frame intervals \(frames.availability), n \(frames.measured.count)")
            if !locked { #expect(frames.availability == .measured && !frames.measured.isEmpty) }
            #expect(report.series.first { $0.metric == .layoutPasses }?.availability == .measured)
        }

        kill(pid, SIGKILL)
        do {
            _ = try await channel.request(.ping, timeout: .seconds(10))
            Issue.record("answered after its death")
        } catch {
            #expect(error.code == .disconnected)
            #expect(error.message.contains("signal 9"))
        }
        await channel.close()

        let again = try await HostLauncher().launch(.executable(executable))
        let second = Events(again)
        _ = try await second.next(where: { $0.type == "catalog" })
        try await select(Selection(story: button, args: ["text": .text("Back again")]), again, second)
        _ = try await capture(button, again, "after-relaunch")
        await again.close()
        #expect(kill(again.hello.process.pid, 0) == -1)
    }

    // MARK: Helpers

    private func report(_ what: String, _ start: ContinuousClock.Instant) { print("MEASURED \(what): \(Int(start.duration(to: .now) / .milliseconds(1))) ms") }
    private func summary(_ values: [Double]) -> String {
        let sorted = values.sorted()
        return String(format: "median %.2f, max %.2f, n %d", sorted[sorted.count / 2], sorted.last ?? 0, sorted.count)
    }

    private func select(_ selection: UILensProtocol.Selection, _ channel: any HostChannel, _ events: Events) async throws {
        #expect(try await channel.request(.select(selection), timeout: .seconds(10)) == .ok)
        guard case .storyStatus(let status) = try await events.next(where: { if case .storyStatus(let status) = $0 { status.story == selection.story } else { false } }) else { return }
        #expect(status.phase == .mounted, "\(status)")
        #expect(status.story == selection.story && status.width > 10 && status.height > 10)
    }

    private func capture(_ story: StoryId, _ channel: any HostChannel, _ name: String) async throws -> (width: Int, height: Int) {
        guard case .image(let image) = try await channel.request(.capture(story), timeout: .seconds(10)) else { throw WireFailure(.malformed, "no image") }
        if let evidence { try image.png.write(to: evidence.appendingPathComponent("\(name).png")) }
        let bitmap = try #require(NSBitmapImageRep(data: image.png))
        return (bitmap.pixelsWide, bitmap.pixelsHigh)
    }

    private func failure(_ channel: any HostChannel, _ message: Message) async -> WireFailure.Code? {
        do { _ = try await channel.request(message, timeout: .seconds(10)); return nil } catch { return error.code }
    }

    private func windows(of pid: pid_t) -> [[CFString: Any]] {
        (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[CFString: Any]] ?? []).filter { $0[kCGWindowOwnerPID] as? pid_t == pid }
    }

    private func press(_ title: String, in pid: pid_t) async throws {
        func search(_ element: AXUIElement, depth: Int) -> AXUIElement? {
            func value(_ key: String) -> CFTypeRef? { var out: CFTypeRef?; AXUIElementCopyAttributeValue(element, key as CFString, &out); return out }
            if value(kAXRoleAttribute) as? String == kAXButtonRole, value(kAXTitleAttribute) as? String == title || value(kAXDescriptionAttribute) as? String == title { return element }
            guard depth > 0 else { return nil }
            // An application lists itself among its children, so its windows are asked for by name.
            for child in value(value(kAXRoleAttribute) as? String == kAXApplicationRole ? kAXWindowsAttribute : kAXChildrenAttribute) as? [AXUIElement] ?? [] { if let found = search(child, depth: depth - 1) { return found } }
            return nil
        }
        var found: AXUIElement?
        // SwiftUI builds its accessibility tree only after the first question about it.
        for _ in 0..<30 {
            found = search(AXUIElementCreateApplication(pid), depth: 12)
            if found != nil { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let button = try #require(found, "no button \"\(title)\" in the host's windows")
        #expect(AXUIElementPerformAction(button, kAXPressAction as CFString) == .success)
    }
}

/// Reads the one event stream for a test that wants the next message of a kind.
private actor Events {
    private var seen: [Message] = []
    init(_ channel: any HostChannel) {
        let events = channel.events
        Task { for await event in events { await self.add(event) } }
    }
    private func add(_ event: Message) { seen.append(event) }
    func next(where wanted: @Sendable (Message) -> Bool) async throws -> Message {
        for _ in 0..<500 {
            if let i = seen.firstIndex(where: wanted) {
                defer { seen.removeSubrange(...i) }
                return seen[i]
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw WireFailure(.timedOut, "The event did not come")
    }
}
#endif
