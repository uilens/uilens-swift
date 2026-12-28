#if os(macOS)
import AppKit
import SwiftUI
import UILensDesktop
import UILensProject
import UILensProtocol
import UILensWatch

/// UILens Desktop. It holds no project code: every story runs in a preview host of its project.
@main
struct UILensApp: App {
    @NSApplicationDelegateAdaptor private var delegate: DesktopDelegate

    var body: some Scene {
        let model = delegate.model
        Window("UILens", id: "main") {
            DesktopView(model: model)
                .frame(minWidth: 900, minHeight: 600)
                .onOpenURL { model.open($0) }
        }
        .defaultSize(width: 1320, height: 860)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Project…") { model.isConnecting = true }.keyboardShortcut("n")
                Button("Open Project…") { model.isChoosing = true }.keyboardShortcut("o")
            }
            CatalogCommands(state: model.current?.manager)
        }
    }
}

@MainActor
final class DesktopDelegate: NSObject, NSApplicationDelegate {
    let model: DesktopModel = {
        let options = DesktopOptions()
        var tools = ProjectSession.Tools()
        if let host = options.host, let project = options.project.map(Project.id) {
            // Only the project it was named for; the others have hosts of their own.
            let build = tools.builder
            tools.builder = { $0.id == project ? PrebuiltHost(url: host) : build($0, $1, $2) }
        }
        return DesktopModel(options: options, tools: tools)
    }()
    private var termination: (any DispatchSourceSignal)?
    private var isStopping = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        // An unbundled executable starts as a background process; make it an app with a window.
        NSApplication.shared.setActivationPolicy(.regular)
        // A plain SIGTERM would skip the quit path, which stops the hosts and saves.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { Self.quit() } }
        source.resume()
        termination = source
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let snapshot = model.options.snapshot { Task { await takeSnapshot(to: snapshot) } }
        // Scripts use these two; they must not take the keyboard from a person who is typing.
        if model.options.snapshot == nil, model.options.host == nil { NSApplication.shared.activate() }
    }

    /// Folders from Finder, the Dock and `open -a UILens <folder>`, also while running.
    func application(_ application: NSApplication, open urls: [URL]) { urls.forEach(model.open) }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !isStopping else { return .terminateLater }
        isStopping = true
        let finish = Task {
            await model.stop()
            sender.reply(toApplicationShouldTerminate: true)
        }
        // A host or compiler that will not end must not keep the application from ending.
        Task {
            try? await Task.sleep(for: .seconds(8))
            finish.cancel()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// Waits for the first still image or a failure, saves the window and quits.
    private func takeSnapshot(to url: URL) async {
        for _ in 0..<1200 {
            if model.current?.isSettled ?? (model.options.project == nil || model.problem != nil || model.isConnecting) { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        try? await Task.sleep(for: .milliseconds(1500))
        do { if try !WindowSnapshot.save(to: url) { complain("There is no window to save") } } catch { complain("Cannot save the snapshot: \(error.localizedDescription)") }
        Self.quit()
    }

    /// `terminate` waits in a loop of its own. Called from the main queue it would block that queue,
    /// and with it every task that stops a host.
    private static func quit() {
        RunLoop.main.perform {
            MainActor.assumeIsolated {
                // AppKit ignores `terminate` while a sheet or an alert is open.
                for window in NSApplication.shared.windows { window.preventsApplicationTerminationWhenModal = false }
                NSApplication.shared.terminate(nil)
            }
        }
    }

    private func complain(_ text: String) { FileHandle.standardError.write(Data((text + "\n").utf8)) }
}
/// Stands in for the compiler when `--host` names a host that is already built.
struct PrebuiltHost: ProjectHostBuilding {
    let url: URL
    func build(configuration: HostProcess.Configuration, onLine: (@Sendable (String) -> Void)?) async -> HostBuildOutcome {
        let exists = FileManager.default.isExecutableFile(atPath: url.path)
        return HostBuildOutcome(artifact: exists ? (url.pathExtension == "app" ? .macApp(url) : .executable(url)) : nil,
                                result: CommandResult(status: exists ? 0 : 1, output: exists ? "" : "There is no preview host at \(url.path)"),
                                diagnostics: [], command: "", reused: true)
    }
}
#else
@main enum UILensApp { static func main() { print("UILens Desktop runs on macOS") } }
#endif
