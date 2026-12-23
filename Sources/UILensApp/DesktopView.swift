#if os(macOS)
import SwiftUI
import UILensProject
import UILensProtocol
import UILensWatch

/// The window: the project in front, and the way to the others.
struct DesktopView: View {
    @Bindable var model: DesktopModel

    var body: some View {
        Group {
            if let session = model.current {
                // Another project gets views of its own: no scroll position or field text crosses over.
                SessionView(session: session).id(session.id)
            } else {
                ContentUnavailableView {
                    Label("No Project Is Open", systemImage: "square.stack.3d.up")
                } description: {
                    Text("Connect a Swift package or an Xcode project to see its components. UILens builds a separate preview target and changes nothing in your app. Opening a project runs its build, plugins included, as Xcode does, so open only projects you trust.")
                } actions: {
                    Button("New Project…") { model.isConnecting = true }.buttonStyle(.borderedProminent).accessibilityIdentifier("uilens.project.new")
                    Button("Open Project…") { model.isChoosing = true }.accessibilityIdentifier("uilens.project.open")
                }
            }
        }
        .navigationTitle(model.current?.project.config.name ?? "UILens")
        .toolbar { ToolbarItem(placement: .navigation) { ProjectMenu(model: model) } }
        .sheet(isPresented: $model.isConnecting, onDismiss: model.connectEnded) {
            NewProjectView(folder: model.folderToConnect) { url in
                model.isConnecting = false
                model.open(url)
            }
        }
        .fileImporter(isPresented: $model.isChoosing, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { model.open(url) }
        }
        .alert("The project cannot be opened", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
            Button("OK") {}
            Button("New Project…") { model.isConnecting = true }
        } message: { Text(model.problem ?? "") }
    }
}

struct ProjectMenu: View {
    @Bindable var model: DesktopModel
    @State private var simulators: [Simulator] = []

    var body: some View {
        Menu {
            ForEach(model.projects) { entry in
                Toggle(isOn: Binding(get: { model.selected == entry.id }, set: { _ in model.show(entry) })) {
                    Text(entry.name)
                    Text((entry.path as NSString).abbreviatingWithTildeInPath)
                }
            }
            if !model.projects.isEmpty { Divider() }
            Button("New Project…") { model.isConnecting = true }
            Button("Open Project…") { model.isChoosing = true }
            if let entry = model.projects.first(where: { $0.id == model.selected }) {
                Divider()
                if needsSimulator {
                    Picker("Simulator", selection: Binding(get: { model.current?.simulator ?? "" }, set: { model.setSimulator($0, for: entry) })) {
                        ForEach(simulators) { Text($0.title).tag($0.udid) }
                    }
                }
                Picker("Build Preview Host", selection: Binding(get: { entry.configuration ?? .debug }, set: { model.setConfiguration($0, for: entry) })) {
                    Text("Debug").tag(HostProcess.Configuration.debug)
                    Text("Optimized").tag(HostProcess.Configuration.optimized)
                }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([entry.root]) }
                Button("Remove \(entry.name) from UILens") { model.remove(entry) }
            }
        } label: { Label("Projects", systemImage: "square.stack.3d.up") }
        .help("Projects")
        .accessibilityIdentifier("uilens.projects")
        .task(id: model.selected) { if needsSimulator { simulators = await Simulator.available() } }
    }

    private var needsSimulator: Bool {
        if case .xcode(_, _, let platform, _, _)? = model.current?.project.config.host { platform != .macOS } else { false }
    }
}

struct Simulator: Identifiable, Hashable {
    var udid: String
    var title: String
    var id: String { udid }

    static func available() async -> [Simulator] {
        struct List: Decodable { var devices: [String: [Device]] }
        struct Device: Decodable { var udid: String; var name: String }
        let listed = await Command.run(["xcrun", "simctl", "list", "devices", "available", "--json"])
        // Warnings of the tool come before the JSON.
        guard listed.succeeded, let start = listed.output.firstIndex(of: "{"), let list = try? JSONDecoder().decode(List.self, from: Data(listed.output[start...].utf8)) else { return [] }
        return list.devices.filter { $0.key.contains("iOS") }.flatMap { runtime, devices -> [Simulator] in
            let version = runtime.split(separator: ".").last.map { $0.replacingOccurrences(of: "iOS-", with: "").replacingOccurrences(of: "-", with: ".") } ?? runtime
            return devices.map { Simulator(udid: $0.udid, title: "\($0.name) (iOS \(version))") }
        }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}
#endif
