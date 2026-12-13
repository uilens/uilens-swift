#if os(iOS)
import SwiftUI
import UILensCore
import UILensManager
import UILensRuntime

/// The catalog scene for iPhone and iPad (the iOS counterpart of `CatalogScene`). Use it as the
/// whole body of a development-only app target:
///
///     @main struct Catalog: App {
///         var body: some Scene { MobileCatalogScene("My Catalog", stories: [ButtonStories.self]) }
///     }
///
/// The split view collapses into a navigation stack on iPhone and the inspector becomes a sheet,
/// so the same `ManagerView` gives native navigation on both idioms.
public struct MobileCatalogScene<Tests: View>: Scene {
    @State private var state: ManagerState
    @State private var reload: ReloadMonitor
    @Environment(\.scenePhase) private var phase
    let tests: (ManagerState) -> Tests
    private let store: FileStore

    @MainActor
    public init(_ title: String, stories: [any UILensStoriesType.Type], @ViewBuilder tests: @escaping (ManagerState) -> Tests) {
        let (options, store, state) = CatalogBootstrap.start(title, stories: stories)
        self.store = store
        self.tests = tests
        _state = State(initialValue: state)
        _reload = State(initialValue: ReloadMonitor(url: options.statusFile))
    }

    public var body: some Scene {
        WindowGroup {
            ManagerView(state: state, reload: reload.status) { tests(state) }
        }
        // iOS may kill a backgrounded app without notice, so the debounced snapshot is written now.
        .onChange(of: phase) { _, new in if new != .active { store.flush() } }
    }
}

extension MobileCatalogScene where Tests == TestsUnavailableView {
    @MainActor
    public init(_ title: String, stories: [any UILensStoriesType.Type]) {
        self.init(title, stories: stories) { _ in TestsUnavailableView() }
    }
}
#endif
