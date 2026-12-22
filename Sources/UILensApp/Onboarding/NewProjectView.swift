#if os(macOS)
import SwiftUI
import UILensCore
import UILensProject
import UILensProtocol

/// Connects a project: choose a folder, look at what was found and what would be written, write it,
/// build the preview host.
struct NewProjectView: View {
    var folder: URL?
    /// Gets the project's folder once it has a `uilens.json`.
    var onDone: (URL) -> Void
    @State private var flow: OnboardingFlow
    @State private var isChoosing = false
    @Environment(\.dismiss) private var dismiss

    init(folder: URL? = nil, flow: OnboardingFlow = OnboardingFlow(), onDone: @escaping (URL) -> Void) {
        (self.folder, self.onDone, _flow) = (folder, onDone, State(initialValue: flow))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider()
            HStack { buttons }.padding(12)
        }
        .frame(minWidth: 560, minHeight: 420)
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { flow.choose(url) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first, url.hasDirectoryPath, !flow.isWorking else { return false }
            flow.choose(url)
            return true
        }
        .task(id: folder) { if let folder, !flow.isWorking { flow.choose(folder) } }
        .onDisappear { flow.reset() }
    }

    @ViewBuilder private var content: some View {
        if flow.phase == .choosing {
            ContentUnavailableView {
                Label("Connect a Project", systemImage: "folder.badge.plus")
            } description: {
                Text("Choose the folder of a Swift package or an Xcode project. UILens shows what it would add before it writes anything.")
            } actions: {
                Button("Choose Folder…") { isChoosing = true }.buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(flow.root?.lastPathComponent ?? "").font(.title2.bold())
                    Text(flow.root?.path ?? "").font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                }
                if let problem = flow.problem {
                    Label { Text(problem).textSelection(.enabled) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                }
                switch flow.phase {
                case .detecting: ProgressView("Reading the project…").controlSize(.small)
                case .choosing, .reviewing, .applying: DetectionView(flow: flow)
                case .ready, .building, .built: BuildView(flow: flow)
                }
            }
            .padding()
        }
    }

    @ViewBuilder private var buttons: some View {
        if flow.phase != .choosing, !flow.isWorking { Button("Another Folder…") { isChoosing = true } }
        Spacer()
        if !flow.isWorking { Button("Close") { dismiss() }.keyboardShortcut(.cancelAction) }
        if flow.needsDownload { Button("Download Packages") { flow.allowDownloads() }.help("Downloads the packages listed above") }
        switch flow.phase {
        case .reviewing, .applying:
            Button("Add UILens") { flow.apply() }.keyboardShortcut(.defaultAction).disabled(flow.plan == nil || flow.isWorking)
        case .ready:
            if let root = flow.project?.root { Button("Open Without Building") { onDone(root) } }
            Button("Build Preview Host") { flow.build() }.keyboardShortcut(.defaultAction).disabled(flow.needsSimulator && flow.simulator.isEmpty)
        case .building:
            Button("Cancel") { flow.cancelBuild() }.keyboardShortcut(.cancelAction)
        case .built:
            if let root = flow.project?.root { Button("Open") { onDone(root) }.keyboardShortcut(.defaultAction) }
        case .choosing, .detecting: EmptyView()
        }
    }
}

/// What was found, what can be chosen, and the diff.
private struct DetectionView: View {
    @Bindable var flow: OnboardingFlow

    var body: some View {
        if let detection = flow.detection {
            DisclosureGroup("Found") {
                Text(detection.summary.joined(separator: "\n")).font(.callout).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
            if detection.sources.count > 1 {
                ScrollView {
                    VStack(alignment: .leading) {
                        ForEach(detection.sources) { source in
                            Toggle(isOn: chosen(source.id)) { Text(source.name) + Text("  \(source.kind)").foregroundStyle(.secondary) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 110).fixedSize(horizontal: false, vertical: true)
            }
            if detection.sources.contains(where: { $0.platforms.count > 1 }) {
                Picker("Preview on", selection: $flow.platform) {
                    Text("Automatic").tag(ApplePlatform?.none)
                    Text("Mac").tag(ApplePlatform?.some(.macOS))
                    Text("iPhone and iPad Simulator").tag(ApplePlatform?.some(.iOS))
                }
                .fixedSize()
            }
        }
        if let plan = flow.plan {
            ForEach(plan.notes, id: \.self) { Text($0).font(.callout).foregroundStyle(.secondary) }
            Text("Files UILens would write").font(.headline)
            List(plan.changes) { change in
                DisclosureGroup {
                    ScrollView(.horizontal) { Text(change.diff).font(.callout.monospaced()).textSelection(.enabled) }
                } label: {
                    Label(change.path, systemImage: change.before == nil ? "plus.circle" : "pencil.circle")
                }
            }
            .listStyle(.bordered)
        }
        if flow.phase == .applying { ProgressView("Writing…").controlSize(.small) }
    }

    private func chosen(_ id: String) -> Binding<Bool> {
        Binding { flow.selection.contains(id) } set: { on in if on { flow.selection.insert(id) } else { flow.selection.remove(id) } }
    }
}

/// Progress, errors with their place, and the command.
private struct BuildView: View {
    @Bindable var flow: OnboardingFlow

    var body: some View {
        if flow.phase == .ready, flow.problem == nil {
            Label("The project is connected. Its preview host is built next, not your application.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        }
        if flow.phase == .built { Label("The preview host is built.", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
        if flow.needsSimulator, flow.phase != .building {
            TextField("Simulator UDID", text: $flow.simulator, prompt: Text("from xcrun simctl list devices available")).textFieldStyle(.roundedBorder)
        }
        if flow.phase == .building {
            HStack {
                ProgressView().controlSize(.small)
                Text(flow.output.last ?? "Building…").lineLimit(1).truncationMode(.middle)
            }
        }
        if !flow.diagnostics.isEmpty {
            List(Array(flow.diagnostics.enumerated()), id: \.offset) { _, diagnostic in
                VStack(alignment: .leading) {
                    Text(diagnostic.message)
                    Text("\(diagnostic.file):\(diagnostic.line):\(diagnostic.column)").font(.callout).foregroundStyle(.secondary)
                }
                .textSelection(.enabled)
            }
            .listStyle(.bordered)
        }
        if !flow.output.isEmpty {
            DisclosureGroup("Build output") {
                ScrollView([.horizontal, .vertical]) {
                    Text((flow.command.isEmpty ? [] : [flow.command, ""]).joined(separator: "\n") + flow.output.joined(separator: "\n"))
                        .font(.caption.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 220)
            }
        }
    }
}
#endif
