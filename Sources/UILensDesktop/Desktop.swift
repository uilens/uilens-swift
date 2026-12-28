#if os(macOS)
import AppKit
import SwiftUI
import UILensCore
import UILensManager
import UILensRuntime

/// The catalog window for a registry. Use it as the whole body of a development-only app:
///
///     @main struct Catalog: App {
///         var body: some Scene { CatalogScene("My Catalog", stories: [ButtonStories.self]) }
///     }
public struct CatalogScene<Tests: View>: Scene {
    let title: String
    @State private var state: ManagerState
    @State private var reload: ReloadMonitor
    let tests: (ManagerState) -> Tests
    private let store: FileStore
    private let snapshot: URL?

    @MainActor
    public init(_ title: String, stories: [any UILensStoriesType.Type], @ViewBuilder tests: @escaping (ManagerState) -> Tests) {
        let (options, store, state) = CatalogBootstrap.start(title, stories: stories)
        self.title = title
        self.store = store
        self.tests = tests
        self.snapshot = options.snapshot
        _state = State(initialValue: state)
        _reload = State(initialValue: ReloadMonitor(url: options.statusFile))
        // A SwiftPM executable starts as a background process; make it a regular app with a window.
        NSApplication.shared.setActivationPolicy(.regular)
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [store] _ in
            store.flush()
        }
    }

    public var body: some Scene {
        Window(title, id: "catalog") {
            ManagerView(state: state, reload: reload.status) { tests(state) }
                .frame(minWidth: 900, minHeight: 600)
                .onAppear {
                    NSApplication.shared.activate()
                    if let snapshot { WindowSnapshot.schedule(to: snapshot, store: store) }
                }
        }
        .defaultSize(width: 1320, height: 860)
        .commands { CatalogCommands(state: state) }
    }
}

extension CatalogScene where Tests == TestsUnavailableView {
    @MainActor
    public init(_ title: String, stories: [any UILensStoriesType.Type]) {
        self.init(title, stories: stories) { _ in TestsUnavailableView() }
    }
}

/// Renders the app's own key window into a PNG; needs no screen-recording permission.
@MainActor
public enum WindowSnapshot {
    static func schedule(to url: URL, store: FileStore) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            do {
                guard try save(to: url) else { exit(3) }
                store.flush()
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("Cannot save the snapshot: \(error)\n".utf8))
                exit(1)
            }
        }
    }

    /// False when there is no window to draw.
    public static func save(to url: URL) throws -> Bool {
        guard let window = NSApplication.shared.windows.first(where: { $0.isVisible && $0.contentView != nil }),
              let view = window.contentView?.superview ?? window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return false }
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: url)
        print("Saved \(url.path) (\(rep.pixelsWide)×\(rep.pixelsHigh) px)")
        return true
    }
}

/// Keyboard navigation and Mode A undo/redo.
public struct CatalogCommands: Commands {
    /// Nil while no catalog is shown.
    let state: ManagerState?
    public init(state: ManagerState?) { self.state = state }

    public var body: some Commands {
        CommandGroup(replacing: .undoRedo) {
            Button("Undo Control Change") { state?.undo() }.keyboardShortcut("z").disabled(state?.undoStack.isEmpty != false)
            Button("Redo Control Change") { state?.redo() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(state?.redoStack.isEmpty != false)
        }
        CommandMenu("Story") { Group {
            Button("Next Story") { state?.select(offset: 1) }.keyboardShortcut(.downArrow, modifiers: [.command, .option])
            Button("Previous Story") { state?.select(offset: -1) }.keyboardShortcut(.upArrow, modifiers: [.command, .option])
            Divider()
            Button("Reset All Controls") { state?.resetAll() }.keyboardShortcut("r", modifiers: [.command, .option])
            Button("New Instance") { state?.current?.remount() }.keyboardShortcut("n", modifiers: [.command, .option])
            Divider()
            Button("Zoom to 100%") { if let state, let id = state.selected { state.update(id) { $0.zoom = 100; $0.zoomMode = .percent } } }.keyboardShortcut("0")
            Button("Fit") { if let state, let id = state.selected { state.update(id) { $0.zoomMode = .fit } } }.keyboardShortcut("9")
            Button("Actual Pixels") { if let state, let id = state.selected { state.update(id) { $0.zoomMode = .pixels } } }.keyboardShortcut("1")
        }.disabled(state == nil) }
    }
}
#endif
