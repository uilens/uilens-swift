import SwiftUI
import UILensCore
import UILensRuntime

/// The catalog window: sidebar, story column and side panel (KMP `Manager`). The sidebar and
/// inspector use the native split view and inspector instead of KMP's fixed 280/300 columns.
public struct ManagerView<Tests: View>: View {
    @Bindable var state: ManagerState
    let reload: ReloadStatus?
    let tests: Tests
    @State private var showInspector: Bool

    public init(state: ManagerState, reload: ReloadStatus? = nil, @ViewBuilder tests: () -> Tests) {
        self.state = state
        self.reload = reload
        self.tests = tests()
        // On iPhone the inspector is a sheet that would cover the story at launch.
        #if os(iOS)
        _showInspector = State(initialValue: UIDevice.current.userInterfaceIdiom != .phone)
        #else
        _showInspector = State(initialValue: true)
        #endif
    }

    public var body: some View {
        NavigationSplitView {
            SidebarView(state: state)
                .navigationSplitViewColumnWidth(min: 220, ideal: 280, max: 420)
        } detail: {
            StoryColumn(state: state, reload: reload)
                .inspector(isPresented: $showInspector) {
                    SideTabsView(state: state, tests: tests)
                        .inspectorColumnWidth(min: 260, ideal: 300, max: 460)
                        .modifier(CompactInspectorSheet())
                }
                .toolbar {
                    ToolbarItem(placement: Self.inspectorPlacement) {
                        Button { showInspector.toggle() } label: { Label("Controls and tests", systemImage: "slider.horizontal.3") }
                            .help("Controls and tests")
                            .accessibilityIdentifier("uilens.inspector")
                    }
                }
        }
    }
}

extension ManagerView {
    // The detail column's own bar: on a collapsed iPhone split view the window-level primary
    // action is not shown next to the story.
    #if os(iOS)
    static var inspectorPlacement: ToolbarItemPlacement { .topBarTrailing }
    #else
    static var inspectorPlacement: ToolbarItemPlacement { .primaryAction }
    #endif
}

extension ManagerView where Tests == TestsUnavailableView {
    public init(state: ManagerState, reload: ReloadStatus? = nil) {
        self.init(state: state, reload: reload) { TestsUnavailableView() }
    }
}

struct StoryColumn: View {
    let state: ManagerState
    let reload: ReloadStatus?

    #if os(iOS)
    static var actionsHeight: CGFloat { UIDevice.current.userInterfaceIdiom == .phone ? 110 : 180 }
    #else
    static let actionsHeight: CGFloat = 180
    #endif

    var body: some View {
        VStack(spacing: 0) {
            if let instance = state.current {
                StoryHeaderView(story: instance.registered)
                Divider()
                CanvasToolbarView(state: state, id: instance.id)
                Divider()
                if let reload, reload.phase == .failed { StaleBuildBanner(status: reload) }
                if let bar = state.previewBar { bar(); Divider() }
                CanvasView(state: state, instance: instance)
                    // The next main-queue turn after the canvas appears is its first committed frame.
                    .onAppear { DispatchQueue.main.async { state.firstFrameDrawn() } }
                    .frame(minHeight: 200)
                Divider()
                ActionsPanelView(state: state).frame(height: Self.actionsHeight)
            } else if state.registry.stories.isEmpty {
                ContentUnavailableView("This project has no stories yet.", systemImage: "square.dashed",
                    description: Text("Add a stories type to the registry; see the README's quick start."))
            } else {
                ContentUnavailableView("Select a story", systemImage: "sidebar.left")
            }
            Divider()
            StatusLineView(state: state, reload: reload)
        }
    }
}

/// Controls and Tests tabs of the side panel (KMP `SideTab`), and Profiling where a preview host is
/// connected.
public struct SideTabsView<Tests: View>: View {
    @Bindable var state: ManagerState
    let tests: Tests

    public var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: Binding(get: { tab }, set: { state.sideTab = $0 })) {
                Text("Controls").tag(SideTab.controls)
                Text("Tests").tag(SideTab.tests)
                if state.profiling != nil { Text("Profiling").tag(SideTab.profiling) }
            }
            .pickerStyle(.segmented).labelsHidden().padding(8)
            .accessibilityIdentifier("uilens.sidetab")
            switch tab {
            case .controls:
                if let instance = state.current { ControlsPanelView(state: state, instance: instance) } else { Spacer() }
            case .tests:
                if let model = state.tests, model.hasCatalog {
                    TestsPanelView(model: model, story: state.selected)
                } else {
                    tests
                }
            case .profiling:
                if let model = state.profiling { ProfilingPanel(state: state, model: model) }
            }
        }
    }

    /// A saved Profiling tab is kept but not shown in a catalog that cannot profile.
    private var tab: SideTab { state.sideTab == .profiling && state.profiling == nil ? .controls : state.sideTab }
}

public struct TestsUnavailableView: View {
    public init() {}
    public var body: some View {
        ContentUnavailableView("No test runner", systemImage: "checklist",
                               description: Text("Run uilens watch for this catalog: it finds the tests and runs what you ask for here."))
    }
}

/// Where the inspector becomes a sheet (iPhone), keep it half height and let the story above it
/// take touches, so a control change and its effect are visible together.
private struct CompactInspectorSheet: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .presentationDetents([.medium, .large])
            .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        #else
        content
        #endif
    }
}
