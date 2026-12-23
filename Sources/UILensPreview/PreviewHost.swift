import SwiftUI
import UILensCore
import UILensProfiler
import UILensProtocol
import UILensRuntime
import UILensTransport

/// This process's side of the conversation: does what the desktop asks, one message at a time, and
/// reports what the story does.
@MainActor
final class PreviewHost {
    static let capabilities: [Capability] = [.liveArgs, .actions, .capture, .profiling] + PreviewStage.capabilities

    private static var shared: PreviewHost?

    let title: String
    let stage: PreviewStage
    private let registry: StoryRegistry
    private let log = ActionLog()
    private let telemetry = RenderTelemetry()
    private let process: HostProcess
    /// Read at launch: `HostConnection` clears the environment it was started with.
    private let context: ProfileContext
    private var instance: StoryInstance?
    private var connection: HostConnection?
    private var profile: (id: UInt64, task: Task<Void, Never>)?

    /// Nil when nobody waits for this process.
    static func start(_ title: String, stories: [any UILensStoriesType.Type]) -> PreviewHost? {
        if let shared { return shared }
        writeIndexIfAsked(stories)
        #if os(macOS)
        // A SwiftPM executable starts as a background process. For the desktop it becomes one with
        // windows but no Dock icon, so that starting it takes neither focus nor attention.
        NSApplication.shared.setActivationPolicy(HostConnection.isExpected ? .accessory : .regular)
        #endif
        guard HostConnection.isExpected else {
            #if os(macOS)
            DispatchQueue.main.async {
                let window = NSWindow(contentViewController: NSHostingController(rootView: OpenInDesktopView(title: title)))
                window.title = title
                // Kept by the application's window list; releasing it on close would release it twice.
                window.isReleasedWhenClosed = false
                window.center()
                window.makeKeyAndOrderFront(nil)
                NSApplication.shared.activate()
            }
            #endif
            return nil
        }
        let host = PreviewHost(title, registry: StoryRegistry(stories))
        shared = host
        Task { await host.run() }
        return host
    }

    private init(_ title: String, registry: StoryRegistry) {
        (self.title, self.registry) = (title, registry)
        process = .current(title: title)
        let environment = ProcessInfo.processInfo.environment
        context = ProfileContext(process: process, toolchain: environment[HostVariables.toolchain], commit: environment[HostVariables.commit])
        stage = PreviewStage(title: title)
        log.onRecord = { [weak self] event in
            self?.connection?.send(.action(ActionRecord(story: event.story, name: event.name, arguments: event.arguments, time: event.time)))
        }
    }

    /// Same files and exit codes as the catalog's `--write-index`.
    private static func writeIndexIfAsked(_ stories: [any UILensStoriesType.Type]) {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--write-index"), flag + 1 < arguments.count else { return }
        let directory = URL(fileURLWithPath: arguments[flag + 1]), registry = StoryRegistry(stories)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try registry.index().encode().write(to: directory.appendingPathComponent("index.json"), options: .atomic)
            try registry.appleIndex().encode().write(to: directory.appendingPathComponent("apple-index.json"), options: .atomic)
            for issue in registry.issues { say(issue) }
            print("Wrote \(registry.stories.count) stories to \(directory.path)")
            exit(registry.issues.isEmpty ? 0 : 2)
        } catch {
            say("Cannot write the index: \(error)")
            exit(1)
        }
    }

    private static func say(_ text: String) { FileHandle.standardError.write(Data((text + "\n").utf8)) }

    // MARK: Conversation

    private func run() async {
        do {
            // `_exit`, because this runs while a story may be blocking the main thread, and running
            // its exit handlers from here would race with it. Without a desktop nothing is worth saving.
            let connection = try await HostConnection.join(process: process, capabilities: Self.capabilities, onDisconnect: { _exit(0) })
            self.connection = connection
            connection.send(.catalog(CatalogPayload(index: try registry.index().encode(), appleIndex: try registry.appleIndex().encode(), issues: registry.issues)))
            for await request in connection.requests { await answer(request, on: connection) }
        } catch {
            Self.say("UILens: \(error)")
            exit(1)
        }
    }

    private func answer(_ request: Envelope, on connection: HostConnection) async {
        do throws(WireFailure) {
            switch request.message {
            case .ping: connection.reply(to: request.id, .ok)
            case .shutdown: exit(0)
            case .cancel(let id): if profile?.id == id { profile?.task.cancel() }
            case .window(let placement):
                stage.place(placement)
                connection.reply(to: request.id, .ok)
            case .profile(let profile): try start(profile, id: request.id, on: connection)
            case .capture(let story):
                try requireMounted(story)
                await stage.settle()
                connection.reply(to: request.id, .image(CapturedImage(story: story, png: try stage.capture(), scale: stage.scale)))
            // The desktop's own changes would spoil what is being measured.
            case .select, .setArgs, .setEnvironment, .remount:
                guard profile == nil else { throw WireFailure(.busy, "A profile is running; stop it to change the story") }
                try await change(request, on: connection)
            case let other: throw WireFailure(.unsupported, "This preview host does not know \"\(other.type)\"")
            }
        } catch {
            connection.reply(to: request.id, .failure(error))
        }
    }

    private func change(_ request: Envelope, on connection: HostConnection) async throws(WireFailure) {
        switch request.message {
        case .select(let selection):
            let made = try makeInstance(selection)
            mount(made)
            connection.reply(to: request.id, .ok)
        case .setArgs(let update):
            let instance = try requireMounted(update.story)
            let start = ContinuousClock.now
            instance.args.resetAll()
            let rejected = instance.args.load(update.args)
            await stage.commit()
            connection.reply(to: request.id, .argsResult(ArgsResult(revision: update.revision, rejected: rejected, renderMillis: start.duration(to: .now) / .milliseconds(1))))
            // No waiting for late views: a slider sends the next change at once.
            reportStatus()
            return
        case .setEnvironment(let environment):
            guard let instance else { throw WireFailure(.unknownStory, "No story is selected") }
            instance.environment = environment
            stage.environment = environment
            connection.reply(to: request.id, .ok)
        case .remount(let story):
            try requireMounted(story).remount()
            connection.reply(to: request.id, .ok)
        default: break
        }
        await stage.settle()
        reportStatus()
    }

    @discardableResult
    private func requireMounted(_ story: StoryId) throws(WireFailure) -> StoryInstance {
        guard let instance, instance.id == story else { throw WireFailure(.unknownStory, "The story \(story) is not the one on the preview") }
        return instance
    }

    private func reportStatus() {
        guard let instance else { return }
        let size = stage.contentSize
        let platforms = instance.content?.platforms ?? []
        let status = if let failure = instance.failure {
            StoryStatus(story: instance.id, phase: .failed, message: failure)
        } else if !platforms.contains(where: ApplePlatform.current.contains) {
            StoryStatus(story: instance.id, phase: .unsupported, message: "This story runs on \(platforms.map(\.rawValue).joined(separator: ", "))")
        } else {
            StoryStatus(story: instance.id, phase: .mounted, width: size.width, height: size.height)
        }
        connection?.send(.storyStatus(status))
    }

    // MARK: Profiling

    private func start(_ request: ProfileRequest, id: UInt64, on connection: HostConnection) throws(WireFailure) {
        guard profile == nil else { throw WireFailure(.busy, "Another profile is running") }
        if let problem = request.problem { throw WireFailure(.malformed, problem) }
        let before = instance
        let profiler = StoryProfiler(surface: self, context: context)
        profile = (id, Task {
            await stage.beginMeasuring()
            let answer: Message
            do throws(WireFailure) {
                answer = .profileEvent(.finished(try await profiler.run(request) { connection.reply(to: id, .profileEvent(.progress(completed: $0, total: $1))) }))
            } catch { answer = .failure(error) }
            stage.endMeasuring()
            connection.reply(to: id, answer)
            profile = nil
            // The desktop still shows what it had selected.
            if let before, instance !== before { mount(before) }
        })
    }
}

extension PreviewHost: ProfileSurface {
    func makeInstance(_ selection: UILensProtocol.Selection) throws(WireFailure) -> StoryInstance {
        guard let story = registry.story(selection.story) else { throw WireFailure(.unknownStory, "\(title) has no story \(selection.story)") }
        let made = StoryInstance(story, log: log, telemetry: telemetry, environment: selection.environment)
        let rejected = made.args.load(selection.args)
        for (name, reason) in rejected.sorted(by: { $0.key < $1.key }) { connection?.send(.log("\(selection.story): \(name) was not applied (\(reason))")) }
        return made
    }

    func mount(_ instance: StoryInstance) {
        self.instance = instance
        stage.environment = instance.environment
        stage.show(instance)
        StoryProfiler.noteShown(instance.id)
    }

    func unmount() {
        instance = nil
        stage.show(nil)
    }

    var hostView: NativeView? { instance == nil ? nil : stage.storyView }
}

/// The story at the size the catalog gives it: its viewport, or its own ideal size.
struct StageContent: View {
    let instance: StoryInstance?

    var body: some View {
        if let instance {
            if let viewport = instance.registered.entry.viewport {
                StoryHostView(instance: instance)
                    .frame(width: CGFloat(viewport.width), height: CGFloat(viewport.height))
                    .clipped()
                    .id(ObjectIdentifier(instance))
            } else {
                StoryHostView(instance: instance).fixedSize().id(ObjectIdentifier(instance))
            }
        }
    }
}
