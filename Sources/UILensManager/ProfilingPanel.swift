import SwiftUI
import UILensCore
import UILensProfile
import UILensProtocol
import UniformTypeIdentifiers

/// Measures the selected story in the connected preview host and shows every metric with what it
/// means and how far to trust it.
struct ProfilingPanel: View {
    let state: ManagerState
    @Bindable var model: ProfilingModel
    @State private var showSetup = true
    @State private var export: ExportDocument?
    @State private var importing: ImportPurpose?

    enum ImportPurpose { case baseline, budgets }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            if let problem = model.problem {
                Text(problem).font(ManagerType.code).foregroundStyle(ManagerColors.statusError).lineLimit(6).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8).background(ManagerColors.statusError.opacity(0.08))
                    .accessibilityIdentifier("uilens.profiling.problem")
                Divider()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let host = ProfilingStatus.host(model.readiness) { ProfilingBanner(status: host).accessibilityIdentifier("uilens.profiling.host") }
                    if let run = ProfilingStatus.run(model.phase) {
                        ProfilingBanner(status: run, progress: progress).accessibilityIdentifier("uilens.profiling.status")
                    }
                    ProfilingSetupForm(model: model, args: specs, interactions: state.selected.flatMap(state.registry.story)?.apple.interactions ?? [], expanded: $showSetup)
                    if let report = model.report {
                        ProfilingResults(model: model, report: report, selected: state.selected, load: { importing = $0 })
                    } else if model.phase == .idle, model.canStart {
                        Text("No run yet. Choose a scenario and press Start.").font(ManagerType.small).foregroundStyle(ManagerColors.textSecondary)
                            .frame(maxWidth: .infinity).padding(.vertical, 12)
                            .accessibilityIdentifier("uilens.profiling.empty")
                    }
                    #if os(macOS)
                    InstrumentsHint(model: model)
                    #endif
                }
                .padding(10)
            }
        }
        // The client has no event for a host that comes or goes, and asking costs nothing.
        .task {
            while !Task.isCancelled {
                await model.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onChange(of: model.phase) { old, new in
            guard old.isActive, !new.isActive, let status = ProfilingStatus.run(new) else { return }
            AccessibilityNotification.Announcement("Profiling: \(status.title)").post()
        }
        .fileImporter(isPresented: Binding(get: { importing != nil }, set: { if !$0 { importing = nil } }), allowedContentTypes: [.json]) { [importing] result in
            switch result {
            case .success(let url): if importing == .budgets { model.loadBudgets(url) } else { model.loadBaseline(url) }
            case .failure(let error): model.problem = error.localizedDescription
            }
        }
        .fileExporter(isPresented: Binding(get: { export != nil }, set: { if !$0 { export = nil } }), document: export,
                      contentType: export?.type ?? .json, defaultFilename: export?.name) { result in
            if case .failure(let error) = result { model.problem = "Cannot export: \(error.localizedDescription)" }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("uilens.profiling")
    }

    private var specs: [ArgSpec] { state.current?.registered.entry.args.filter(\.isEditable) ?? [] }

    private var progress: Double? {
        switch model.phase {
        case .running(let done, let total), .stopping(let done, let total): total > 0 ? min(max(Double(done) / Double(total), 0), 1) : 0
        default: nil
        }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            if model.phase.isActive {
                Button("Stop", role: .cancel) { model.cancel() }
                    .disabled({ if case .stopping = model.phase { true } else { false } }())
                    .keyboardShortcut(".", modifiers: .command)
                    .help("Stop and keep what was measured (⌘.)").accessibilityIdentifier("uilens.profiling.stop")
            } else {
                Button("Start", action: start)
                    .disabled(!model.canStart || state.current == nil)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("Profile the selected story with its current args (⌘↩)").accessibilityIdentifier("uilens.profiling.start")
            }
            Spacer(minLength: 0)
            Menu("Export") {
                Button("JSON report…") { save(.json) }
                Button("CSV samples…") { save(.commaSeparatedText) }
            }
            .fixedSize().disabled(model.report == nil)
            .accessibilityIdentifier("uilens.profiling.export")
        }
        .buttonStyle(.bordered).controlSize(.small).padding(8)
    }

    private func start() {
        guard let instance = state.current else { return }
        model.start(UILensProtocol.Selection(story: instance.id, args: instance.args.overrides.mapValues(\.value), environment: state.resolvedEnvironment(for: instance.id)),
                    args: specs)
    }

    private func save(_ type: UTType) {
        guard let report = model.report else { return }
        do {
            let name = report.request.selection.story.value.replacingOccurrences(of: "/", with: "-") + "-" + report.request.scenario.name
            export = ExportDocument(data: type == .json ? try ReportFile.json(report) : ReportCSV.data(report), type: type, name: name)
        } catch { model.problem = "Cannot export: \(error)" }
    }
}

struct ExportDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json, .commaSeparatedText]
    let data: Data, type: UTType, name: String
    init(data: Data, type: UTType, name: String) { (self.data, self.type, self.name) = (data, type, name) }
    init(configuration: ReadConfiguration) throws { throw CocoaError(.featureUnsupported) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct ProfilingBanner: View {
    let status: ProfilingStatus
    var progress: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label { Text(status.title).foregroundStyle(ManagerColors.textPrimary) } icon: { Image(systemName: status.symbol).foregroundStyle(status.color) }
                .font(ManagerType.callout)
            if let progress { ProgressView(value: progress).controlSize(.small).tint(status.color) }
            if !status.detail.isEmpty {
                Text(status.detail).font(ManagerType.caption).foregroundStyle(ManagerColors.textSecondary).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(status.color.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
        .accessibilityElement(children: .combine)
    }
}

/// Scenario and counts of the next run.
struct ProfilingSetupForm: View {
    @Bindable var model: ProfilingModel
    let args: [ArgSpec]
    let interactions: [String]
    @Binding var expanded: Bool

    var body: some View {
        ProfilingSection("Setup", expanded: $expanded) {
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                row("Scenario") {
                    Picker("Scenario", selection: $model.setup.kind) { ForEach(ProfilingSetup.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                        .labelsHidden().fixedSize().accessibilityIdentifier("uilens.profiling.scenario")
                }
                switch model.setup.kind {
                case .mount: EmptyView()
                case .argChange:
                    row("Arg") {
                        if args.isEmpty { Text("This story has no editable args").font(ManagerType.caption).foregroundStyle(ManagerColors.textSecondary) } else {
                            Picker("Arg", selection: $model.setup.arg) { ForEach(args, id: \.name) { Text($0.name).tag($0.name) } }
                                .labelsHidden().fixedSize().accessibilityIdentifier("uilens.profiling.arg")
                        }
                    }
                    row("Values") { text("value, value", "Values to alternate, separated by commas", $model.setup.values, id: "values") }
                case .interaction:
                    row("Name") {
                        if interactions.isEmpty { Text("This story declares no interactions").font(ManagerType.caption).foregroundStyle(ManagerColors.textSecondary) } else {
                            Picker("Interaction", selection: $model.setup.interaction) { ForEach(interactions, id: \.self) { Text($0).tag($0) } }
                                .labelsHidden().fixedSize().accessibilityIdentifier("uilens.profiling.interaction")
                        }
                    }
                case .observe:
                    row("Duration") { number("Duration of one iteration in milliseconds", $model.setup.durationMillis, unit: "ms each", id: "duration") }
                }
                row("Warm-up") { number("Warm-up iterations", $model.setup.warmup, unit: "not in the summary", id: "warmup") }
                row("Repeat") { number("Measured iterations", $model.setup.iterations, unit: "measured", id: "iterations") }
                row("Timeout") { number("Timeout in seconds", $model.setup.timeoutSeconds, unit: "s for the whole run", id: "timeout") }
                row("Label") { text("optional", "Label of the run", $model.setup.label, id: "label") }
            }
            .controlSize(.small).disabled(model.phase.isActive)
        }
        .onChange(of: args.map(\.name), initial: true) { chooseArg() }
        .onChange(of: model.setup.arg) { suggest() }
        .onChange(of: interactions, initial: true) {
            if !interactions.contains(model.setup.interaction) { model.setup.interaction = interactions.first ?? "" }
        }
    }

    /// Another story has other args; a name it lacks would only fail at the start.
    private func chooseArg() {
        if !args.contains(where: { $0.name == model.setup.arg }) { model.setup.arg = args.first?.name ?? "" }
    }
    private func suggest() { model.setup.values = args.first { $0.name == model.setup.arg }.map(ProfilingSetup.suggestedValues) ?? "" }

    private func row(_ title: String, @ViewBuilder _ control: () -> some View) -> some View {
        GridRow {
            Text(title).font(ManagerType.small).foregroundStyle(ManagerColors.textSecondary).accessibilityHidden(true)
            control()
        }
    }
    private func text(_ prompt: String, _ label: String, _ value: Binding<String>, id: String) -> some View {
        TextField(label, text: value, prompt: Text(prompt)).labelsHidden().textFieldStyle(.roundedBorder).font(ManagerType.small)
            .accessibilityLabel(label).accessibilityIdentifier("uilens.profiling.\(id)")
    }
    private func number(_ label: String, _ value: Binding<Int>, unit: String, id: String) -> some View {
        HStack(spacing: 6) {
            TextField(label, value: value, format: .number.grouping(.never)).labelsHidden().textFieldStyle(.roundedBorder).font(ManagerType.small)
                .monospacedDigit().multilineTextAlignment(.trailing).frame(width: 64)
                .accessibilityLabel(label).accessibilityIdentifier("uilens.profiling.\(id)")
            Text(unit).font(ManagerType.caption).foregroundStyle(ManagerColors.textSecondary).accessibilityHidden(true)
        }
    }
}

/// A titled part of the panel that folds.
struct ProfilingSection<Content: View>: View {
    let title: String
    let expanded: Binding<Bool>
    let content: Content
    init(_ title: String, expanded: Binding<Bool>, @ViewBuilder content: () -> Content) { (self.title, self.expanded, self.content) = (title, expanded, content()) }

    var body: some View {
        // The group clips its content, and a field draws its border just outside its frame.
        DisclosureGroup(isExpanded: expanded) { content.padding(.top, 6).padding([.horizontal, .bottom], 2).frame(maxWidth: .infinity, alignment: .leading) } label: {
            Text(title).font(ManagerType.callout).foregroundStyle(ManagerColors.textPrimary).accessibilityAddTraits(.isHeader)
        }
    }
}

struct ProfilingResults: View {
    let model: ProfilingModel
    let report: ProfileReport
    let selected: StoryId?
    let load: (ProfilingPanel.ImportPurpose) -> Void
    @State private var open: Set<MetricId> = []
    @State private var sections: Set<String> = ["Metrics", "Stalls", "Comparison", "Budgets"]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            section("Metrics") {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(model.summaries) { summary in
                        Divider()
                        MetricRow(summary: summary, open: Binding(get: { isOpen(summary.id) }, set: { _ in open.formSymmetricDifference([summary.id]) }))
                    }
                    if model.summaries.isEmpty { note("The report has no metrics.") }
                }
            }
            section("Stalls") { StallList(spans: report.spans, warmup: report.request.warmup) }
            section("Comparison") { comparison }
            section("Budgets") { budgets }
        }
    }

    /// The first metric with samples starts open: its chart shows what the others hide.
    private func isOpen(_ id: MetricId) -> Bool { open.contains(id) != (model.summaries.first { $0.distribution != nil }?.id == id) }

    private func section(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        ProfilingSection(title, expanded: Binding(get: { sections.contains(title) }, set: { if $0 { sections.insert(title) } else { sections.remove(title) } }), content: content)
    }

    private var header: some View {
        let process = report.context.process
        return VStack(alignment: .leading, spacing: 2) {
            if !model.reportIsCurrent { Text("Earlier run").font(ManagerType.caption.weight(.semibold)).foregroundStyle(ManagerColors.statusBusy) }
            Text(report.request.selection.story.value).font(ManagerType.callout).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(ManagerColors.textPrimary)
            Text(([report.request.label] + [report.request.scenario.summary, "\(report.request.warmup) + \(report.request.iterations) iterations",
                 report.startedAt.formatted(date: .abbreviated, time: .standard)]).filter { !$0.isEmpty }.joined(separator: " · "))
            Text("\(process.title) · \(process.platform.rawValue) \(process.osVersion) · \(process.device)")
            if process.configuration == .debug {
                Label("Debug build: slower than what users run", systemImage: "ladybug").accessibilityIdentifier("uilens.profiling.debug")
            }
            if selected != report.request.selection.story { Label("Another story is selected", systemImage: "info.circle") }
        }
        .font(ManagerType.caption).foregroundStyle(ManagerColors.textSecondary).textSelection(.enabled)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("uilens.profiling.header")
    }

    private func note(_ text: String) -> some View {
        Text(text).font(ManagerType.caption).foregroundStyle(ManagerColors.textSecondary).fixedSize(horizontal: false, vertical: true)
    }

    private var comparison: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button("Use as baseline") { model.useAsBaseline() }.accessibilityIdentifier("uilens.profiling.useBaseline")
                Button("Open…") { load(.baseline) }.help("Compare with a saved JSON report").accessibilityIdentifier("uilens.profiling.openBaseline")
                if model.baseline != nil { Button("Clear") { model.clearBaseline() } }
            }
            .buttonStyle(.bordered).controlSize(.small)
            if let comparison = model.comparison {
                note("Baseline: \(model.baselineName)")
                if !comparison.warnings.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        Label("The runs differ in more than the code", systemImage: "exclamationmark.triangle")
                            .font(ManagerType.caption.weight(.semibold)).foregroundStyle(ManagerColors.textPrimary)
                        ForEach(comparison.warnings) { note($0.message) }
                    }
                    .padding(6).frame(maxWidth: .infinity, alignment: .leading)
                    .background(ManagerColors.fill, in: RoundedRectangle(cornerRadius: 6))
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("uilens.profiling.warnings")
                }
                ForEach(comparison.changes) { ChangeRow(change: $0) }
                note("Medians. A change counts as beyond the spread when it is larger than the interquartile range of both runs; that is a hint, not a significance test.")
            } else {
                note("No baseline. Keep this run as one, or open a saved report.")
            }
        }
    }

    private var budgets: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button("Open…") { load(.budgets) }.help("Load a budget file").accessibilityIdentifier("uilens.profiling.openBudgets")
                if model.budgets != nil { Button("Clear") { model.clearBudgets() } }
            }
            .buttonStyle(.bordered).controlSize(.small)
            if model.budgets == nil { note("No budget file. Without one no run passes or fails.") }
            else if model.budgetResults.isEmpty { note("\(model.budgetName) has no budget for this story.") }
            ForEach(Array(model.budgetResults.enumerated()), id: \.offset) { BudgetRow(result: $0.element) }
        }
    }
}

struct MetricRow: View {
    let summary: MetricSummary
    @Binding var open: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { open.toggle() } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(summary.series.title).font(ManagerType.small.weight(.semibold)).foregroundStyle(ManagerColors.textPrimary)
                        if let scale, !scale.symbol.isEmpty { Text(scale.symbol).font(ManagerType.caption).foregroundStyle(ManagerColors.textSecondary) }
                        Spacer(minLength: 4)
                        if let badge { Text(badge).font(ManagerType.caption).foregroundStyle(ManagerColors.textSecondary).padding(.horizontal, 5).background(ManagerColors.fill, in: Capsule()) }
                        Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(ManagerColors.textSecondary)
                    }
                    if let d = summary.distribution, let scale {
                        HStack(alignment: .top, spacing: 4) {
                            cell("p50", scale.number(d.p50)); cell("p95", scale.number(d.p95))
                            cell("min", scale.number(d.min)); cell("max", scale.number(d.max))
                            cell("IQR", d.interquartileRange.map { scale.number($0) } ?? "–")
                        }
                    } else {
                        Text("Unknown: \(summary.missing ?? "not measured")").font(ManagerType.caption).foregroundStyle(ManagerColors.textSecondary)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken).accessibilityValue(open ? "Expanded" : "Collapsed")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { open.toggle() }
            .accessibilityIdentifier("uilens.profiling.metric.\(summary.id)")
            if open { details }
        }
        .padding(.vertical, 6)
    }

    private var scale: ValueScale? { summary.distribution.map { ValueScale(summary.series.unit, for: [$0.min, $0.max]) } }

    private var badge: String? {
        switch summary.series.availability {
        case .measured: nil
        case .estimated: "estimated"
        case .unsupported: "unsupported"
        case .unavailable: "unavailable"
        }
    }

    private var spoken: String {
        guard let d = summary.distribution, let scale else { return "\(summary.series.title), unknown: \(summary.missing ?? "not measured")" }
        return "\(summary.series.title), median \(scale.text(d.p50)), 95th percentile \(scale.text(d.p95)), from \(scale.text(d.min)) to \(scale.text(d.max))"
            + (badge.map { ", \($0)" } ?? "")
    }

    @ViewBuilder private var details: some View {
        // Samples of an unsupported metric mean nothing, whatever the host sent.
        if summary.series.availability.hasValues, !summary.series.samples.isEmpty {
            if SampleChart.canDraw(summary.series.samples) { SampleChart(summary: summary).padding(.top, 8) } else {
                Text("The samples are too large to draw; the export has them.").font(ManagerType.caption).foregroundStyle(ManagerColors.textSecondary)
            }
        }
        VStack(alignment: .leading, spacing: 3) {
            if let memory = summary.memory, let scale {
                Text("Peak \(scale.text(memory.peak)) · change over the run \(scale.text(memory.delta, signed: true))").foregroundStyle(ManagerColors.textPrimary)
            }
            if let d = summary.distribution, let scale {
                Text("\(d.count) measured · mean \(scale.text(d.mean))" + (d.standardDeviation.map { " · standard deviation \(scale.text($0))" } ?? ""))
            }
            if case .estimated(let reason) = summary.series.availability { Text("Estimated: \(reason)") }
            Text(summary.series.definition)
        }
        .font(ManagerType.caption).foregroundStyle(ManagerColors.textSecondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }

    private func cell(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).font(.system(size: 10)).foregroundStyle(ManagerColors.textSecondary)
            Text(value).font(ManagerType.caption).monospacedDigit().foregroundStyle(ManagerColors.textPrimary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Spans the host reported, longest first, because those are the ones to look at.
struct StallList: View {
    let spans: [ProfileSpan]
    let warmup: Int
    static let limit = 50

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if spans.isEmpty { Text("None reported.") }
            ForEach(Array(spans.sorted { $0.durationMillis > $1.durationMillis }.prefix(Self.limit).enumerated()), id: \.offset) { _, span in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(MetricUnit.milliseconds.text(span.durationMillis)).foregroundStyle(ManagerColors.textPrimary).monospacedDigit().lineLimit(1).frame(width: 72, alignment: .leading)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(span.name).foregroundStyle(ManagerColors.textPrimary).lineLimit(1)
                        Text("\(span.iteration < warmup ? "warm-up iteration" : "iteration") \(span.iteration), \(MetricUnit.milliseconds.text(span.startMillis)) after the start").monospacedDigit().lineLimit(1)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if spans.count > Self.limit { Text("… and \(spans.count - Self.limit) shorter ones in the export") }
        }
        .font(ManagerType.caption).foregroundStyle(ManagerColors.textSecondary)
        .accessibilityIdentifier("uilens.profiling.stalls")
    }
}

/// No good or bad colour: whether more is worse depends on the metric.
struct ChangeRow: View {
    let change: MetricChange

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).frame(width: 12).accessibilityHidden(true)
                Text(change.title).font(ManagerType.small).lineLimit(1)
                Spacer(minLength: 4)
                Text(change.percent.map { String(format: "%+.1f%%", $0) } ?? change.change.map { change.unit.text($0, signed: true) } ?? "–")
                    .font(ManagerType.small.weight(change.verdict == .beyondSpread ? .semibold : .regular)).monospacedDigit()
            }
            .foregroundStyle(ManagerColors.textPrimary)
            Text(detail).font(ManagerType.caption).foregroundStyle(ManagerColors.textSecondary).padding(.leading, 18).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("uilens.profiling.change.\(change.metric)")
    }

    private var symbol: String {
        switch change.verdict {
        case .unknown: "questionmark"
        case .withinSpread: "equal"
        case .beyondSpread: (change.change ?? 0) > 0 ? "arrow.up" : "arrow.down"
        }
    }

    private var detail: String {
        var parts: [String] = []
        if let a = change.baseline?.p50, let b = change.candidate?.p50, change.change != nil {
            let scale = ValueScale(change.unit, for: [a, b])
            parts.append("\(scale.text(a)) → \(scale.text(b))")
        }
        switch change.verdict {
        case .beyondSpread: parts.append("beyond the spread")
        case .withinSpread: parts.append("within the spread")
        case .unknown(let reason): parts.append(reason)
        }
        return parts.joined(separator: " · ")
    }
}

struct BudgetRow: View {
    let result: BudgetResult

    var body: some View {
        let (symbol, word, color) = switch result.status {
        case .met: ("checkmark.circle", "Met", ManagerColors.statusOK)
        case .exceeded: ("xmark.octagon", "Exceeded", ManagerColors.statusError)
        case .notMeasured: ("questionmark.circle", "Not checked", ManagerColors.textSecondary)
        }
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).foregroundStyle(color)
            Text("\(word): \(result.message)").foregroundStyle(ManagerColors.textPrimary).fixedSize(horizontal: false, vertical: true)
        }
        .font(ManagerType.caption)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("uilens.profiling.budget.\(result.budget.metric).\(result.budget.statistic.rawValue)")
    }
}

#if os(macOS)
struct InstrumentsHint: View {
    let model: ProfilingModel

    var body: some View {
        let application = Instruments.application
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            HStack {
                Text("Instruments").font(ManagerType.callout).foregroundStyle(ManagerColors.textPrimary)
                Spacer()
                Button("Open Instruments") { if let application { Task { if let problem = await Instruments.open(application) { model.problem = problem } } } }
                    .buttonStyle(.bordered).controlSize(.small).disabled(application == nil)
                    .accessibilityIdentifier("uilens.profiling.instruments")
            }
            Text(application == nil ? "Instruments is not installed; it comes with Xcode."
                 : "Choose the Time Profiler template, attach to \(target), record, then press Start here. The run shows in the \(Instruments.track) track, subsystem \(Instruments.subsystem).")
                .font(ManagerType.caption).foregroundStyle(ManagerColors.textSecondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var target: String {
        if case .ready(let process) = model.readiness { "\((process.executable as NSString).lastPathComponent) (pid \(process.pid))" } else { "the preview host" }
    }
}
#endif
