import SwiftUI
import UILensCore
import UILensRuntime

/// Calls made by the selected story's callbacks, newest at the bottom (KMP `Actions`).
public struct ActionsPanelView: View {
    let state: ManagerState
    public init(state: ManagerState) { self.state = state }

    public var body: some View {
        let events = state.log.events.filter { $0.story == state.selected }
        VStack(spacing: 0) {
            PanelHeader("Actions") {
                Button("Clear") { state.log.clear() }.disabled(events.isEmpty).accessibilityIdentifier("uilens.actions.clear")
            }
            Divider()
            if events.isEmpty {
                Text("Callbacks of this story appear here.").font(ManagerType.small).foregroundStyle(ManagerColors.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    List(events) { event in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(event.time, format: .dateTime.hour().minute().second()).font(ManagerType.caption).foregroundStyle(ManagerColors.textSecondary).monospacedDigit()
                            Text(event.name).font(ManagerType.code.weight(.semibold))
                            Text(event.arguments.joined(separator: ", ")).font(ManagerType.code).foregroundStyle(ManagerColors.textSecondary).lineLimit(1)
                        }
                        .id(event.id)
                    }
                    .listStyle(.plain)
                    .onChange(of: events.last?.id) { _, last in if let last { proxy.scrollTo(last, anchor: .bottom) } }
                }
            }
        }
        .accessibilityIdentifier("uilens.actions")
    }
}

/// Render time against the budget, story count and reload outcome (KMP `Status`).
public struct StatusLineView: View {
    let state: ManagerState
    let reload: ReloadStatus?
    public init(state: ManagerState, reload: ReloadStatus?) { (self.state, self.reload) = (state, reload) }

    public var body: some View {
        Group {
            #if os(macOS)
            line
            #else
            // On a phone the line is wider than the screen; scroll it rather than truncate every item.
            ViewThatFits(in: .horizontal) {
                line
                ScrollView(.horizontal, showsIndicators: false) { line }
            }
            #endif
        }
        .lineLimit(1)
        .font(ManagerType.caption)
        .foregroundStyle(ManagerColors.textSecondary)
        .padding(.horizontal, 12).padding(.vertical, 4)
    }

    private var line: some View {
        HStack(spacing: 10) {
            let t = state.telemetry
            Circle().fill(t.overBudget ? ManagerColors.statusError : ManagerColors.statusOK).frame(width: 7, height: 7)
            if let median = t.median, let last = t.last {
                Text("Render \(ms(last)) · median \(ms(median)) of \(t.samples.count)" + (t.overBudget ? " · over the 100 ms budget" : ""))
                    .accessibilityIdentifier("uilens.status.render")
            } else {
                Text("Mode A: change a control to measure render time")
            }
            Divider().frame(height: 12)
            Text(state.registry.stories.count == 1 ? "1 story" : "\(state.registry.stories.count) stories").fixedSize()
            if let reload {
                Divider().frame(height: 12)
                Label(reloadText(reload), systemImage: reloadIcon(reload.phase))
                    .foregroundStyle(reload.phase == .failed ? ManagerColors.statusError : ManagerColors.textSecondary)
                    .accessibilityIdentifier("uilens.status.reload")
                if let controller = state.reloadController {
                    ReloadButtons(controller: controller, building: reload.phase == .building).fixedSize()
                }
            }
            Spacer()
            if !state.notices.isEmpty {
                Menu {
                    ForEach(Array(state.notices.enumerated()), id: \.offset) { Text($0.element) }
                    Divider()
                    Button("Dismiss all") { state.dismissNotices() }
                } label: { Label("\(state.notices.count)", systemImage: "exclamationmark.bubble") }
                .fixedSize()
                .accessibilityIdentifier("uilens.status.notices")
            }
        }
    }

    private func ms(_ d: Duration) -> String {
        let value = Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
        return String(format: "%.1f ms", value)
    }

    private func reloadText(_ r: ReloadStatus) -> String {
        switch r.phase {
        case .idle: "Mode B: watching"
        case .building: "Mode B: rebuilding \(r.changed.first.map { ($0 as NSString).lastPathComponent } ?? "")"
        case .succeeded:
            "Mode B: reloaded by \(r.path)" + (r.buildMillis.map { " · build \($0) ms" } ?? "")
                + (state.reloadMillis.map { " · change to preview \($0) ms" } ?? "")
        // The stale banner above the canvas carries the details.
        case .failed: "Mode B: build failed"
        }
    }

    private func reloadIcon(_ phase: ReloadStatus.Phase) -> String {
        switch phase {
        case .idle: "eye"
        case .building: "hammer"
        case .succeeded: "checkmark.circle"
        case .failed: "xmark.octagon"
        }
    }
}

/// Watch opt-out and manual rebuild, sent to `uilens watch` through `control.json`.
struct ReloadButtons: View {
    @Bindable var controller: ReloadController
    let building: Bool

    var body: some View {
        Toggle("Auto", isOn: Binding(get: { !controller.paused }, set: { controller.paused = !$0 }))
            .toggleStyle(.button)
            .help("Rebuild and relaunch when a watched file is saved")
            .accessibilityIdentifier("uilens.reload.auto")
        Button("Reload") { controller.requestReload() }
            .disabled(building)
            .help("Rebuild and relaunch now")
            .accessibilityIdentifier("uilens.reload.now")
    }
}

/// Banner over a stale preview while the last rebuild failed, with file:line diagnostics.
public struct StaleBuildBanner: View {
    let status: ReloadStatus
    public init(status: ReloadStatus) { self.status = status }
    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Stale preview: the last build failed. Fix the error and save, or press Reload.", systemImage: "exclamationmark.triangle.fill")
                .font(ManagerType.callout)
            ForEach(Array(status.diagnostics.prefix(6).enumerated()), id: \.offset) { _, d in
                Text("\((d.file as NSString).lastPathComponent):\(d.line):\(d.column): \(d.message)").font(ManagerType.code).textSelection(.enabled)
            }
            if status.diagnostics.isEmpty, !status.message.isEmpty {
                Text(status.message).font(ManagerType.code).lineLimit(6).textSelection(.enabled)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ManagerColors.statusError.opacity(0.12))
        .overlay(alignment: .leading) { Rectangle().fill(ManagerColors.statusError).frame(width: 3) }
        .accessibilityIdentifier("uilens.stale")
    }
}
