import AppKit
import Foundation
import os
import Testing
@testable import UILensApp
import UILensCore
import UILensProject
import UILensProtocol
import UILensTransport
import UILensWatch

/// A host without a process: it answers like a real one and ends when told to.
private final class FakeHost: HostChannel, @unchecked Sendable {
    let hello: Hello
    let welcome = Welcome(version: .current, capabilities: [.liveArgs, .actions, .capture, .profiling])
    let events: AsyncStream<Message>
    private let send: AsyncStream<Message>.Continuation
    private let lock = NSLock()
    private var log: [Message] = []
    private var ended: String?
    private(set) var cancels = 0
    private var isBlocked = false
    private var closeTakes = Duration.zero
    private let still: Data

    init(pid: Int32, catalog: CatalogPayload?, still: Data = FakeHost.png(width: 4, height: 2)) {
        hello = Hello(version: .current, sdkVersion: "test", token: "", process: HostProcess(pid: pid, title: "Fake", executable: "/fake", platform: .macOS, osVersion: "", device: "", configuration: .debug),
                      capabilities: welcome.capabilities)
        self.still = still
        (events, send) = AsyncStream.makeStream()
        if let catalog { send.yield(.catalog(catalog)) }
    }

    static func png(width: Int, height: Int) -> Data {
        NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!.representation(using: .png, properties: [:])!
    }

    var received: [Message] { lock.withLock { log } }
    var isClosed: Bool { lock.withLock { ended != nil } }
    func emit(_ message: Message) { send.yield(message) }
    /// A story keeps the main thread: requests time out, and a ping is answered once it is free again.
    func block(_ blocked: Bool) { lock.withLock { isBlocked = blocked } }
    func closeSlowly(_ time: Duration) { lock.withLock { closeTakes = time } }
    func crash() { end("The preview host was killed by signal 9.") }
    private func end(_ reason: String) { lock.withLock { ended = ended ?? reason }; send.finish() }

    func request(_ message: Message, timeout: Duration) async throws(WireFailure) -> Message {
        if let reason = lock.withLock({ log.append(message); return ended }) { throw WireFailure(.disconnected, reason) }
        if lock.withLock({ isBlocked }) {
            guard message == .ping else { throw WireFailure(.timedOut, "no answer") }
            while lock.withLock({ isBlocked }) { do { try await Task.sleep(for: .milliseconds(10)) } catch { throw WireFailure(.cancelled, "") } }
        }
        // What a real host says about a story without a size.
        if case .capture = message, still.isEmpty { throw WireFailure(.storyFailed, "The story has no size") }
        return switch message {
        case .capture(let story): .image(CapturedImage(story: story, png: still, scale: 2))
        case .setArgs(let update): .argsResult(ArgsResult(revision: update.revision, renderMillis: 1))
        default: .ok
        }
    }
    func exchange(_ message: Message) -> AsyncThrowingStream<Message, any Error> {
        AsyncThrowingStream { $0.yield(.profileEvent(.progress(completed: 1, total: 2))); $0.finish() }
    }
    func cancelExchanges() async { lock.withLock { cancels += 1 } }
    func close() async {
        end("closed")
        try? await Task.sleep(for: lock.withLock { closeTakes })
    }
}

/// Hands out hosts and build results one after another; the last one repeats.
private final class Workshop: @unchecked Sendable {
    private let lock = NSLock()
    private var catalogs: [CatalogPayload?]
    private var failures: [String] = []
    private(set) var hosts: [FakeHost] = []
    private(set) var builds: [HostProcess.Configuration] = []
    private(set) var facts: [HostLauncher] = []
    private var blocked = 0
    private(set) var downloads: [Bool] = []
    var needsPackages = false
    private var still: Data?
    init(_ catalogs: CatalogPayload?...) { self.catalogs = catalogs }

    func failNextBuild(_ output: String) { lock.withLock { failures.append(output) } }
    func blockNextBuild() { lock.withLock { blocked += 1 } }
    func sendStills(_ png: Data) { lock.withLock { still = png } }
    var last: FakeHost? { lock.withLock { hosts.last } }
    var launches: Int { lock.withLock { hosts.count } }

    private static let pids = Pids()
    private final class Pids: @unchecked Sendable {
        private let lock = NSLock()
        // Above every real pid, so nothing here can meet a process.
        private var next: Int32 = 900_000
        func take() -> Int32 { lock.withLock { next += 1; return next } }
    }

    private struct Builder: ProjectHostBuilding {
        let shop: Workshop
        let mayDownload: Bool
        func build(configuration: HostProcess.Configuration, onLine: (@Sendable (String) -> Void)?) async -> HostBuildOutcome {
            shop.lock.withLock { shop.downloads.append(mayDownload) }
            if shop.needsPackages, !mayDownload {
                var outcome = HostBuildOutcome(artifact: nil, result: CommandResult(status: 1, output: "This project depends on:\n  https://example.com/kit\nTo download them, run: uilens build --resolve"), diagnostics: [], command: "", reused: false)
                outcome.needsDownload = true
                return outcome
            }
            let failure = shop.lock.withLock { shop.builds.append(configuration); return shop.failures.isEmpty ? nil : shop.failures.removeFirst() }
            // A compiler that only ends when it is stopped.
            if shop.lock.withLock({ shop.blocked > 0 ? { shop.blocked -= 1; return true }() : false }) {
                try? await Task.sleep(for: .seconds(60))
                return HostBuildOutcome(artifact: nil, result: CommandResult(status: 130, output: "interrupted"), diagnostics: [], command: "", reused: false)
            }
            return HostBuildOutcome(artifact: failure == nil ? .executable(URL(fileURLWithPath: "/fake")) : nil, result: CommandResult(status: failure == nil ? 0 : 1, output: failure ?? ""),
                                    diagnostics: [], command: "", reused: false)
        }
    }

    var tools: ProjectSession.Tools {
        var tools = ProjectSession.Tools()
        tools.builder = { [self] _, _, mayDownload in Builder(shop: self, mayDownload: mayDownload) }
        tools.facts = { [self] _ in ("Swift 6", "launch-\(launches + 1)") }
        tools.launch = { [self] _, launcher in
            lock.withLock {
                facts.append(launcher)
                let catalog = catalogs.count > 1 ? catalogs.removeFirst() : catalogs[0]
                let host = still.map { FakeHost(pid: Self.pids.take(), catalog: catalog, still: $0) } ?? FakeHost(pid: Self.pids.take(), catalog: catalog)
                hosts.append(host)
                return host
            }
        }
        tools.debounce = 0.01
        return tools
    }
}

private func catalog(_ stories: [String] = ["One", "Two"], arg: String = "label") -> CatalogPayload {
    let entries = stories.map { #"{"title":["Kit"],"name":"\#($0)","id":"kit--\#($0.lowercased())","args":[{"name":"\#(arg)","type":{"type":"text"}}]}"# }
    let facts = stories.map { #"{"id":"kit--\#($0.lowercased())","source":"swiftui","platforms":["macOS"],"defaults":{"\#(arg)":{"type":"text","value":"hi"}}}"# }
    return CatalogPayload(index: Data(#"{"schemaVersion":1,"stories":[\#(entries.joined(separator: ","))]}"#.utf8),
                          appleIndex: Data(#"{"schemaVersion":1,"discovered":[],"stories":[\#(facts.joined(separator: ","))]}"#.utf8), issues: [])
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ProjectSessionTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("uilens-app-\(UUID().uuidString)")
    private var state: URL { root.appendingPathComponent("state") }
    private let one = try! StoryId("kit--one"), two = try! StoryId("kit--two")

    private func folder(_ name: String) throws -> URL {
        let folder = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Previews/Sources"), withIntermediateDirectories: true)
        try Data("// swift-tools-version:6.0".utf8).write(to: folder.appendingPathComponent("Previews/Package.swift"))
        try Data(#"{"schemaVersion":1,"name":"\#(name)","host":{"kind":"swiftpm","package":"Previews","product":"Preview"},"watch":[]}"#.utf8).write(to: folder.appendingPathComponent("uilens.json"))
        return folder
    }

    private func session(_ shop: Workshop, _ name: String = "App", tools: ProjectSession.Tools? = nil) throws -> ProjectSession {
        ProjectSession(project: try Project.load(root: folder(name)), stateRoot: state, tools: tools ?? shop.tools)
    }

    private func eventually(_ what: String, _ condition: () -> Bool) async throws {
        for _ in 0..<1000 { if condition() { return }; try await Task.sleep(for: .milliseconds(10)) }
        Issue.record("Never happened: \(what)")
        throw CancellationError()
    }

    private func status(_ session: ProjectSession) throws -> ReloadStatus {
        try JSONDecoder().decode(ReloadStatus.self, from: Data(contentsOf: session.directory.appendingPathComponent("status.json")))
    }

    @Test func aRelaunchKeepsStoryArgsAndEnvironment() async throws {
        let shop = Workshop(catalog()), session = try session(shop)
        defer { try? FileManager.default.removeItem(at: root) }
        session.start()
        try await eventually("connected") { session.stills[one] != nil }
        let manager = try #require(session.manager)
        manager.selected = two
        manager.set("label", .text("changed"))
        // One selection for both changes: only the newest state is sent.
        let told = { (host: FakeHost) in host.received.contains { if case .select(let s) = $0 { s.story == two && s.args == ["label": .text("changed")] } else { false } } }
        try await eventually("the change reached the host") { told(shop.last!) }

        session.controller.requestReload()
        try await eventually("a second host") { shop.launches == 2 && session.stills[two] != nil && shop.hosts[0].isClosed }
        try await eventually("the new host was told") { told(shop.last!) }
        manager.set("label", .text("again"))
        try await eventually("a later change is sent alone") { shop.last!.received.contains { if case .setArgs(let u) = $0 { u.args == ["label": .text("again")] } else { false } } }
        #expect(session.manager === manager && manager.selected == two)
        #expect(try status(session).hostPID == shop.last!.hello.process.pid)
        #expect(FileManager.default.fileExists(atPath: session.directory.appendingPathComponent("index.json").path))
        await session.stop()
        #expect(shop.last!.isClosed)
        #expect(try status(session).hostPID == nil)

        // The next start of the desktop finds the same state on disk.
        let again = ProjectSession(project: session.project, stateRoot: state, tools: shop.tools)
        again.start()
        try await eventually("restored") { again.manager != nil }
        #expect(again.manager?.selected == two && again.manager?.current?.args["label"]?.current == .text("again"))
        await again.stop()
    }

    @Test func aFailedBuildKeepsTheHost() async throws {
        let shop = Workshop(catalog()), session = try session(shop)
        defer { try? FileManager.default.removeItem(at: root) }
        session.start()
        try await eventually("connected") { session.stills[one] != nil }
        shop.failNextBuild("/x/Button.swift:3:7: error: cannot find 'foo' in scope")
        session.controller.requestReload()
        try await eventually("the failure is shown") { session.reload.status?.phase == .failed }
        #expect(session.reload.status?.diagnostics.first?.line == 3)
        #expect(session.hostPhase == .running && shop.launches == 1 && !shop.last!.isClosed)
        #expect(try status(session).hostPID == shop.last!.hello.process.pid)
        await session.stop()
    }

    @Test func aStoryWithoutAStillImageSaysWhy() async throws {
        let shop = Workshop(catalog()), session = try session(shop)
        defer { try? FileManager.default.removeItem(at: root) }
        shop.sendStills(Data())
        session.start()
        try await eventually("the reason is shown") { session.problem == "The story has no size" }
        #expect(session.isSettled && session.stills.isEmpty)
        await session.stop()
    }

    @Test func aFailedFirstBuildIsShownAndCanBeRepeated() async throws {
        let shop = Workshop(catalog()), session = try session(shop)
        defer { try? FileManager.default.removeItem(at: root) }
        shop.failNextBuild("broken")
        session.start()
        try await eventually("failed") { session.reload.status?.phase == .failed }
        #expect(session.manager == nil && session.isSettled)
        session.controller.requestReload()
        try await eventually("connected") { session.hostPhase == .running }
        await session.stop()
    }

    @Test func aCrashIsRepairedTwiceAndThenLeftToThePerson() async throws {
        let shop = Workshop(catalog()), session = try session(shop)
        defer { try? FileManager.default.removeItem(at: root) }
        session.start()
        try await eventually("connected") { session.stills[one] != nil }
        for expected in 2...3 {
            shop.last!.crash()
            try await eventually("host \(expected)") { shop.launches == expected && session.hostPhase == .running }
        }
        shop.last!.crash()
        try await eventually("given up") { session.hostPhase == .lost }
        try await Task.sleep(for: .milliseconds(200))
        #expect(shop.launches == 3 && session.channel == nil)
        #expect(session.problem?.contains("signal 9") == true)
        #expect(session.stills[one] != nil && session.manager?.selected == one)
        #expect(try status(session).hostPID == nil)
        await session.dropAndRestart()
        #expect(session.hostPhase == .running && session.problem == nil && shop.builds.count == 1)
        await session.stop()
    }

    @Test func aHostThatAnswersAgainIsShownAgain() async throws {
        let shop = Workshop(catalog()), session = try session(shop)
        defer { try? FileManager.default.removeItem(at: root) }
        session.start()
        try await eventually("connected") { session.stills[one] != nil }
        shop.last!.block(true)
        session.manager?.set("label", .text("slow"))
        try await eventually("the silence is reported") { session.problem?.contains("does not answer") == true }
        let asked = shop.last!.received.count
        shop.last!.block(false)
        try await eventually("nothing is wrong any more") { session.problem == nil }
        #expect(shop.last!.received.dropFirst(asked).contains { if case .capture = $0 { true } else { false } })
        #expect(session.hostPhase == .running && shop.launches == 1)
        await session.stop()
    }

    @Test func theEndOfTheOldHostDoesNotCostTheNewOne() async throws {
        let shop = Workshop(catalog()), session = try session(shop)
        defer { try? FileManager.default.removeItem(at: root) }
        session.start()
        try await eventually("connected") { session.stills[one] != nil }
        shop.last!.closeSlowly(.seconds(1))
        shop.last!.crash()
        try await eventually("the old host is being stopped") { session.channel == nil }
        session.rebuild()
        try await eventually("the next host is there") { shop.launches == 2 && session.hostPhase == .running }
        try await Task.sleep(for: .milliseconds(1200))
        #expect(session.hostPhase == .running && session.problem == nil && shop.launches == 2)
        await session.stop()
    }

    @Test func aProjectThatClosesStopsLookingForTests() async throws {
        let shop = Workshop(catalog())
        defer { try? FileManager.default.removeItem(at: root) }
        let ends = OSAllocatedUnfairLock(initialState: 0)
        var tools = shop.tools
        tools.tests = { _, _, _ throws(ProjectError) in
            try? await Task.sleep(for: .seconds(60))
            ends.withLock { $0 += 1 }
            throw ProjectError("interrupted")
        }
        let session = try session(shop, tools: tools)
        session.start()
        try await eventually("connected") { session.stills[one] != nil }
        session.findTests()
        try await Task.sleep(for: .milliseconds(50))
        await session.stop()
        #expect(ends.withLock { $0 } == 1)
    }

    @Test func anUnusableCatalogLeavesTheGoodHostInPlace() async throws {
        let broken = CatalogPayload(index: Data("not json".utf8), appleIndex: Data(), issues: [])
        let shop = Workshop(catalog(), broken, nil), session = try session(shop)
        defer { try? FileManager.default.removeItem(at: root) }
        session.start()
        try await eventually("connected") { session.stills[one] != nil }
        session.controller.requestReload()
        try await eventually("refused") { shop.launches == 2 && session.reload.status?.phase == .failed }
        #expect(shop.hosts[1].isClosed && !shop.hosts[0].isClosed)
        #expect(session.hostPhase == .running && session.manager?.registry.stories.count == 2)
        #expect(session.reload.status?.message.contains("catalog") == true)

        // A host that ends without a catalog says why it ended.
        session.controller.requestReload()
        try await eventually("a third host") { shop.launches == 3 }
        shop.hosts[2].crash()
        try await eventually("its end is reported") { session.reload.status?.message.contains("signal 9") == true }
        #expect(!shop.hosts[0].isClosed)
        await session.stop()
    }

    @Test func aStoryThatIsGoneIsNamedAndTheRestStays() async throws {
        let shop = Workshop(catalog(), catalog(["Two"], arg: "title")), session = try session(shop)
        defer { try? FileManager.default.removeItem(at: root) }
        session.start()
        try await eventually("connected") { session.stills[one] != nil }
        session.controller.requestReload()
        try await eventually("replaced") { session.manager?.registry.stories.count == 1 }
        #expect(session.manager?.selected == two)
        #expect(session.manager?.notices.contains { $0.contains("kit--one") } == true)
        await session.stop()
    }

    @Test func aHostCannotFloodTheDesktop() async throws {
        let shop = Workshop(catalog()), session = try session(shop)
        defer { try? FileManager.default.removeItem(at: root) }
        shop.sendStills(Data("not a picture".utf8))
        session.start()
        try await eventually("the bad still is reported") { session.problem?.contains("still image") == true }
        #expect(session.stills.isEmpty && session.hostPhase == .running)
        shop.last!.emit(.action(ActionRecord(story: one, name: String(repeating: "n", count: 10_000), arguments: Array(repeating: String(repeating: "a", count: 100_000), count: 500), time: .now)))
        shop.last!.emit(.storyStatus(StoryStatus(story: try StoryId("nobody--here"), phase: .mounted)))
        try await eventually("the action is logged") { session.manager?.log.events.isEmpty == false }
        let entry = try #require(session.manager?.log.events.first)
        #expect(entry.name.count == 200 && entry.arguments.count == 16 && !entry.arguments.contains { $0.count > ActionRecord.maxArgument })
        #expect(session.statuses.isEmpty)
        await session.stop()
    }

    @Test func twoProjectsShareNothing() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try folder("First"), second = try folder("Second"), shop = Workshop(catalog())
        var options = DesktopOptions(["app", "--state-dir", state.path])
        options.project = first
        let model = DesktopModel(options: options, tools: shop.tools)
        let a = try #require(model.current)
        try await eventually("first") { a.stills[one] != nil }
        a.manager?.set("label", .text("only here"))
        model.open(second)
        let b = try #require(model.current)
        try await eventually("second") { b.stills[one] != nil }
        #expect(a !== b && a.manager !== b.manager && a.directory != b.directory)
        #expect(b.manager?.current?.args["label"]?.current == .text("hi"))
        #expect(a.channel?.hello.process.pid != b.channel?.hello.process.pid)
        b.channel.map { ($0 as! FakeHost).crash() }
        try await eventually("only the second host is replaced") { shop.launches == 3 && b.hostPhase == .running }
        #expect(a.hostPhase == .running && a.problem == nil)

        // The same folder again is the same project, and a wrong one changes nothing.
        model.open(first)
        #expect(model.projects.count == 2 && model.current === a && shop.launches == 3)
        model.open(root.appendingPathComponent("Missing"))
        #expect(model.problem != nil && !model.isConnecting && model.current === a && model.projects.count == 2)
        // A folder UILens does not know yet is offered for connecting instead.
        model.problem = nil
        model.open(root)
        #expect(model.isConnecting && model.folderToConnect == root && model.problem == nil && model.current === a && model.projects.count == 2)
        await model.stop()
        #expect(!shop.hosts.contains { !$0.isClosed })

        options.project = nil
        let next = DesktopModel(options: options, tools: shop.tools)
        #expect(next.projects.map(\.name) == ["First", "Second"] && next.selected == a.id && next.sessions.count == 1)
        try await eventually("restored") { next.current?.manager != nil }
        #expect(next.current?.manager?.current?.args["label"]?.current == .text("only here"))
        next.remove(next.projects[0])
        #expect(next.projects.map(\.name) == ["Second"] && next.current?.project.config.name == "Second")
        #expect(FileManager.default.fileExists(atPath: first.appendingPathComponent("uilens.json").path))
        await next.stop()
    }

    @Test func aCancelledBuildIsNoFailureAndKeepsTheHost() async throws {
        let shop = Workshop(catalog()), session = try session(shop)
        defer { try? FileManager.default.removeItem(at: root) }
        shop.blockNextBuild()
        session.start()
        try await eventually("the first build runs") { shop.builds.count == 1 }
        session.cancelBuild()
        try await eventually("cancelled") { session.isCancelled }
        #expect(session.manager == nil && session.problem == nil && shop.launches == 0)

        session.rebuild()
        try await eventually("connected") { session.stills[one] != nil }
        #expect(!session.isCancelled)
        shop.blockNextBuild()
        session.rebuild()
        try await eventually("the third build runs") { shop.builds.count == 3 }
        session.cancelBuild()
        try await eventually("cancelled again") { session.isCancelled }
        let status = try status(session)
        #expect(status.phase == .idle && status.generation == 1 && status.hostPID == shop.last!.hello.process.pid)
        #expect(shop.launches == 1 && session.hostPhase == .running && !shop.last!.isClosed)
        await session.stop()
    }

    @Test func nothingIsDownloadedWithoutAClick() async throws {
        let shop = Workshop(catalog()), session = try session(shop)
        defer { try? FileManager.default.removeItem(at: root) }
        shop.needsPackages = true
        session.start()
        try await eventually("the packages are named") { session.missingPackages != nil && session.shownStatus != nil }
        #expect(session.missingPackages == "This project depends on:\n  https://example.com/kit")
        #expect(session.shownStatus?.phase != .failed && !session.isBuilding)
        session.downloadAndBuild()
        try await eventually("connected") { session.stills[one] != nil }
        #expect(session.missingPackages == nil)
        // The permission does not outlive the build it was given for.
        session.rebuild()
        try await eventually("asked again") { session.missingPackages != nil }
        #expect(shop.downloads == [false, true, false] && session.hostPhase == .running)
        await session.stop()
    }

    @Test func findingTestsDownloadsNothingWithoutAClick() async throws {
        let shop = Workshop(catalog())
        defer { try? FileManager.default.removeItem(at: root) }
        let asked = OSAllocatedUnfairLock(initialState: [Bool]())
        var tools = shop.tools
        tools.tests = { _, _, mayDownload throws(ProjectError) in
            asked.withLock { $0.append(mayDownload) }
            throw mayDownload ? ProjectError("No network") : ProjectError("Missing:\n  https://example.com/kit\nTo download them, run: uilens test --resolve", needsDownload: true)
        }
        let session = try session(shop, tools: tools)
        session.start()
        try await eventually("connected") { session.stills[one] != nil }
        session.findTests()
        try await eventually("the packages are named") { session.missingTestPackages == "Missing:\n  https://example.com/kit" }
        #expect(!session.isTesting && session.problem == nil)
        session.findTests(downloading: true)
        try await eventually("the reason is shown") { session.problem == "No network" }
        #expect(!session.isTesting && session.missingTestPackages == nil && asked.withLock { $0 } == [false, true])
        await session.stop()
    }

    @Test func theSameProjectTwiceIsOneSession() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let shop = Workshop(catalog()), folder = try folder("App"), link = root.appendingPathComponent("Link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)
        var options = DesktopOptions(["app", "--state-dir", state.path])
        options.project = folder
        let model = DesktopModel(options: options, tools: shop.tools), session = try #require(model.current)
        model.open(URL(fileURLWithPath: folder.path + "/", isDirectory: true))
        model.open(link)
        model.open(folder.appendingPathComponent("uilens.json"))
        #expect(model.projects.count == 1 && model.current === session && model.problem == nil)
        try await eventually("connected") { session.stills[one] != nil }
        #expect(shop.builds.count == 1 && shop.launches == 1)
        await model.stop()
    }

    @Test func theConfigurationIsKeptAndReplacesARunningBuild() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let shop = Workshop(catalog())
        var options = DesktopOptions(["app", "--state-dir", state.path])
        options.project = try folder("App")
        let model = DesktopModel(options: options, tools: shop.tools)
        shop.blockNextBuild()
        try await eventually("the debug build runs") { shop.builds == [.debug] }
        model.setConfiguration(.optimized, for: model.projects[0])
        try await eventually("the optimized host is there") { model.current?.hostPhase == .running }
        #expect(shop.builds == [.debug, .optimized] && shop.launches == 1)
        await model.stop()

        options.project = nil
        let next = DesktopModel(options: options, tools: shop.tools)
        try await eventually("built again") { next.current?.hostPhase == .running }
        #expect(shop.builds.last == .optimized && shop.builds.count == 3)
        await next.stop()
    }

    @Test func everyLaunchIsToldTheCommitOfThatMoment() async throws {
        let shop = Workshop(catalog()), session = try session(shop)
        defer { try? FileManager.default.removeItem(at: root) }
        session.start()
        try await eventually("connected") { session.stills[one] != nil }
        shop.last!.crash()
        try await eventually("a second host") { shop.launches == 2 && session.hostPhase == .running }
        #expect(shop.facts.map(\.commit) == ["launch-1", "launch-2"] && shop.facts.map(\.toolchain) == ["Swift 6", "Swift 6"])
        await session.stop()
    }

    @Test func theRevisionFollowsTheRepository() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let project = try Project.load(root: folder("App"))
        #expect(await project.revision() == nil)
        for command in [["init", "-q"], ["add", "."], ["-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false", "commit", "-qm", "one"]] {
            #expect(await Command.run(["git"] + command, in: project.root).succeeded)
        }
        let clean = try #require(await project.revision())
        #expect(clean.count == 12)
        try Data("// changed".utf8).write(to: project.root.appendingPathComponent("Previews/Package.swift"))
        #expect(await project.revision() == clean + "-dirty")
    }

    @Test func theProfilingClientFollowsTheHost() async throws {
        let shop = Workshop(catalog()), session = try session(shop)
        defer { try? FileManager.default.removeItem(at: root) }
        let client = SessionProfilingClient(session: session)
        #expect(await client.readiness() == .noHost)
        await #expect(throws: WireFailure.self) { for try await _ in client.profile(ProfileRequest(selection: .init(story: one))) {} }
        session.start()
        try await eventually("connected") { session.stills[one] != nil }
        let old = shop.last!
        session.controller.requestReload()
        try await eventually("a second host") { shop.launches == 2 && old.isClosed }
        #expect(await client.readiness() == .ready(shop.last!.hello.process))
        await client.cancel()
        #expect(old.cancels == 0 && shop.last!.cancels == 1)
        await session.stop()
        #expect(await client.readiness() == .noHost)
    }
}
