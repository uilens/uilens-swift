import SwiftUI
import UILensCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Grouped tests with their states, a run of the story's tests, all or the selection, cancel,
/// and the details of the selected test (KMP `TestsPanel`). Showing a failed snapshot's images
/// never touches the canvas: they live in this panel.
struct TestsPanelView: View {
    @Bindable var model: TestsModel
    let story: StoryId?
    @State private var onlyStory = false

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            if let problem = model.problem {
                Text(problem).font(ManagerType.code).foregroundStyle(ManagerColors.statusError)
                    .lineLimit(6).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                    .background(ManagerColors.statusError.opacity(0.08))
                    .accessibilityIdentifier("uilens.tests.problem")
                Divider()
            }
            tree
            if let id = model.selected, let node = model.node(id) {
                Divider()
                TestDetailsView(model: model, node: node).frame(maxHeight: 340)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("uilens.tests")
    }

    private var storyTests: [TestId] { model.tests(of: story) }

    private var toolbar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button("Run story") { model.run(storyTests) }
                    .disabled(model.running || storyTests.isEmpty)
                    .help("Run the tests that name this story with .stories(...)")
                    .accessibilityIdentifier("uilens.tests.runStory")
                Button("Run all") { model.runAll() }
                    .disabled(model.running || model.nodes.isEmpty)
                    .accessibilityIdentifier("uilens.tests.runAll")
                Spacer(minLength: 0)
                if model.running {
                    Button("Cancel", role: .cancel) { model.cancel() }.accessibilityIdentifier("uilens.tests.cancel")
                } else {
                    Button { model.findAgain() } label: { Image(systemName: "arrow.clockwise") }
                        .help("Find tests again").accessibilityIdentifier("uilens.tests.reload")
                }
            }
            .buttonStyle(.bordered).controlSize(.small)
            HStack(spacing: 8) {
                Toggle("Only this story", isOn: $onlyStory).toggleStyle(.switch).controlSize(.mini)
                    .font(ManagerType.caption).accessibilityIdentifier("uilens.tests.onlyStory")
                Spacer(minLength: 0)
                Text(model.engine ?? "").font(ManagerType.caption).foregroundStyle(ManagerColors.textSecondary)
            }
        }
        .padding(8)
    }

    private var tree: some View {
        let rows = model.rows(story: onlyStory ? story : nil)
        return List(selection: $model.selected) {
            ForEach(rows, id: \.node.id) { row in
                TestRowView(model: model, node: row.node, depth: row.depth)
                    .tag(row.node.id)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { model.run([row.node.id]) }
                    .onTapGesture { model.selected = row.node.id }
            }
        }
        .listStyle(.plain)
        .overlay {
            if rows.isEmpty {
                Text(onlyStory ? "No test names this story." : "No tests found.")
                    .font(ManagerType.small).foregroundStyle(ManagerColors.textSecondary)
            }
        }
        .accessibilityIdentifier("uilens.tests.tree")
    }
}

struct TestRowView: View {
    let model: TestsModel
    let node: TestNode
    let depth: Int

    var body: some View {
        let status = model.status(node.id)
        HStack(spacing: 6) {
            if node.isTest {
                Color.clear.frame(width: 12)
            } else {
                Button {
                    if model.collapsed.contains(node.id) { model.collapsed.remove(node.id) } else { model.collapsed.insert(node.id) }
                } label: {
                    Image(systemName: model.collapsed.contains(node.id) ? "chevron.right" : "chevron.down").font(.system(size: 9, weight: .semibold))
                }
                .buttonStyle(.borderless).frame(width: 12)
                .accessibilityIdentifier("uilens.test.fold.\(node.id.value)")
            }
            Text(status.glyph).font(ManagerType.code).foregroundStyle(TestStatusColor.of(status)).frame(width: 14)
                .accessibilityLabel(status.word)
                .accessibilityIdentifier("uilens.test.status.\(node.id.value)")
            Text(node.name).font(node.isTest ? ManagerType.small : ManagerType.small.weight(.semibold)).lineLimit(1)
            if model.isStale(node.id) {
                Text("stale").font(ManagerType.caption).foregroundStyle(ManagerColors.textSecondary)
                    .padding(.horizontal, 4).background(ManagerColors.fill, in: Capsule())
                    .help("Run before the last rebuild: the code it tested has changed")
                    .accessibilityIdentifier("uilens.test.stale.\(node.id.value)")
            }
            Spacer(minLength: 4)
            if node.isTest, let result = model.result(node.id), result.status != .cancelled {
                Text("\(result.durationMillis) ms").font(ManagerType.caption).foregroundStyle(ManagerColors.textSecondary).monospacedDigit()
            }
        }
        .padding(.leading, CGFloat(depth) * 12)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("uilens.test.\(node.id.value)")
    }
}

enum TestStatusColor {
    static func of(_ status: TestStatus) -> Color {
        switch status {
        case .passed: ManagerColors.statusOK
        case .failed: ManagerColors.statusError
        case .running, .queued: ManagerColors.statusBusy
        default: ManagerColors.textSecondary
        }
    }
}

/// The selected test: state, time, message, log and images; re-run runs that test alone.
struct TestDetailsView: View {
    let model: TestsModel
    let node: TestNode
    @State private var role: ArtifactRole = .diff
    @State private var showLog = false
    @State private var showMessage = false
    @State private var enlarged: TestArtifact?

    var body: some View {
        let result = model.result(node.id)
        let status = model.status(node.id)
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("\(status.glyph) \(status.word)").font(ManagerType.callout).foregroundStyle(TestStatusColor.of(status))
                        .accessibilityIdentifier("uilens.tests.details.status")
                    if let result, result.status != .cancelled { Text("\(result.durationMillis) ms").font(ManagerType.caption).foregroundStyle(ManagerColors.textSecondary) }
                    Spacer()
                    Button(node.isTest ? "Re-run" : "Run group") { model.run([node.id]) }
                        .buttonStyle(.bordered).controlSize(.small).disabled(model.running)
                        .accessibilityIdentifier("uilens.tests.rerun")
                }
                Text(node.id.value).font(ManagerType.caption).foregroundStyle(ManagerColors.textSecondary).textSelection(.enabled)
                if model.isStale(node.id) {
                    Label("Stale: the code changed after this run", systemImage: "clock.arrow.circlepath")
                        .font(ManagerType.caption).foregroundStyle(ManagerColors.textSecondary)
                }
                if !node.stories.isEmpty {
                    Text("Stories: " + node.stories.map(\.value).joined(separator: ", ")).font(ManagerType.caption).foregroundStyle(ManagerColors.textSecondary)
                }
                // Images first: for a snapshot they say more than the message does.
                if let artifacts = result?.artifacts, !artifacts.isEmpty { images(artifacts) }
                if let message = result?.message, !message.isEmpty {
                    Text(message).font(ManagerType.code).textSelection(.enabled)
                        .lineLimit(showMessage ? nil : 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(6).background(ManagerColors.fill, in: RoundedRectangle(cornerRadius: 6))
                        .accessibilityIdentifier("uilens.tests.message")
                    if message.split(separator: "\n").count > 6 || message.count > 400 {
                        Button(showMessage ? "Show less" : "Show all") { showMessage.toggle() }
                            .buttonStyle(.borderless).font(ManagerType.caption)
                    }
                }
                if !model.log.isEmpty {
                    DisclosureGroup("Run log", isExpanded: $showLog) {
                        Text(model.log.split(separator: "\n").suffix(80).joined(separator: "\n"))
                            .font(.system(size: 10, design: .monospaced)).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(ManagerType.caption)
                }
            }
            .padding(8)
        }
        .sheet(item: $enlarged) { artifact in ArtifactSheet(artifact: artifact) }
        .accessibilityIdentifier("uilens.tests.details")
    }

    @ViewBuilder private func images(_ artifacts: [TestArtifact]) -> some View {
        let roles = [ArtifactRole.expected, .actual, .diff].filter { role in artifacts.contains { $0.role == role } }
        let current = roles.contains(role) ? role : (roles.last ?? .actual)
        if roles.count > 1 {
            Picker("Image", selection: $role) {
                ForEach(roles, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            .accessibilityIdentifier("uilens.tests.artifactRole")
        }
        if let artifact = artifacts.first(where: { $0.role == current }) {
            ArtifactImage(path: artifact.path)
                .onTapGesture { enlarged = artifact }
                .accessibilityIdentifier("artifact:\(artifact.role.rawValue)")
            Text(artifact.name).font(ManagerType.caption).foregroundStyle(ManagerColors.textSecondary)
        }
    }
}

extension TestArtifact: Identifiable {
    public var id: String { path }
}

struct ArtifactImage: View {
    let path: String
    var body: some View {
        if let image = Self.load(path) {
            image.resizable().interpolation(.none).aspectRatio(contentMode: .fit)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(ManagerColors.borderSubtle))
        } else {
            Text("Cannot open \(path)").font(ManagerType.caption).foregroundStyle(ManagerColors.statusError)
        }
    }

    static func load(_ path: String) -> Image? {
        #if os(macOS)
        NSImage(contentsOfFile: path).map { Image(nsImage: $0) }
        #else
        UIImage(contentsOfFile: path).map { Image(uiImage: $0) }
        #endif
    }
}

/// One image at full size, for a closer look than the narrow panel allows.
struct ArtifactSheet: View {
    let artifact: TestArtifact
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text(artifact.name).font(ManagerType.callout)
                Spacer()
                Button("Done") { dismiss() }.accessibilityIdentifier("uilens.tests.artifactDone")
            }
            ScrollView([.horizontal, .vertical]) { ArtifactImage(path: artifact.path) }
        }
        .padding()
        .frame(minWidth: 600, minHeight: 360)
    }
}
