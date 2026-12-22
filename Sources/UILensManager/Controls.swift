import SwiftUI
import UILensCore
import UILensRuntime

/// Typed editors for the selected story's args, with per-arg and full reset (KMP `Controls`).
/// Every edit is Mode A: it goes through validation into the live args, never into source.
public struct ControlsPanelView: View {
    let state: ManagerState
    let instance: StoryInstance
    public init(state: ManagerState, instance: StoryInstance) { (self.state, self.instance) = (state, instance) }

    public var body: some View {
        VStack(spacing: 0) {
            PanelHeader("Controls") {
                Button("Reset all") { state.resetAll() }
                    .disabled(instance.args.all.allSatisfy(\.isDefault))
                    .accessibilityIdentifier("uilens.controls.resetAll")
            }
            Divider()
            if instance.args.all.isEmpty {
                ContentUnavailableView("No args", systemImage: "slider.horizontal.3", description: Text("This story declares no args."))
            } else {
                Form {
                    ForEach(instance.args.all, id: \.spec.name) { arg in
                        ArgRow(state: state, arg: arg)
                    }
                }
                .formStyle(.grouped)
            }
            VariantsBar(state: state, instance: instance)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("uilens.controls")
    }
}

struct ArgRow: View {
    let state: ManagerState
    let arg: any AnyArg

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(arg.spec.name).font(ManagerType.callout)
                Text(arg.spec.type.displayName).font(ManagerType.caption).foregroundStyle(ManagerColors.textSecondary)
                Spacer()
                if !arg.isDefault && arg.spec.isEditable {
                    Button("Reset") { state.reset(arg.spec.name) }.buttonStyle(.borderless).font(ManagerType.caption)
                        .accessibilityIdentifier("uilens.reset.\(arg.spec.name)")
                }
            }
            ValueEditor(state: state, arg: arg)
            if let reason = state.rejection(for: arg.spec.name) {
                Text(reason).font(ManagerType.caption).foregroundStyle(ManagerColors.statusError)
                    .accessibilityIdentifier("uilens.rejected.\(arg.spec.name)")
            }
        }
    }
}

/// Picks the editor the arg's control asks for.
struct ValueEditor: View {
    let state: ManagerState
    let arg: any AnyArg

    var body: some View {
        let name = arg.spec.name
        Group {
            switch (arg.spec.control, arg.current) {
            case (.readOnly, let value):
                Text(value.displayText).font(ManagerType.code).foregroundStyle(ManagerColors.textSecondary).textSelection(.enabled)
            case (.text, .text(let text)):
                TextField(name, text: Binding(get: { text }, set: { state.set(name, .text($0)) }), axis: .vertical)
                    .labelsHidden().lineLimit(1...4)
            case (.switch, .boolean(let on)):
                Toggle(name, isOn: Binding(get: { on }, set: { state.set(name, .boolean($0)) })).labelsHidden().toggleStyle(.switch)
            case (.select, .enumCase(let selected)):
                SelectControl(options: options, selected: selected) { state.set(name, .enumCase($0)) }
            case (.range(let lo, let hi, let step), let value):
                RangeControl(value: value, lo: lo, hi: hi, step: step, isInteger: arg.spec.type == .integer) { state.set(name, $0) }
            case (.number, let value):
                ValueField(value: value, isInteger: arg.spec.type == .integer, commit: { state.set(name, $0) },
                           invalid: { state.note("\(name): \($0)") })
            case (.color, .color(let color)):
                ColorControl(color: color) { state.set(name, .color($0)) }
            case (.alignment, .alignment(let value)):
                AlignmentControl(value: value, axis: axis) { state.set(name, .alignment($0)) }
            default:
                Text(arg.current.displayText).font(ManagerType.code)
            }
        }
        .accessibilityIdentifier("uilens.control.\(name)")
    }

    private var options: [String] { if case .enumeration(let o) = arg.spec.type { o } else { [] } }
    private var axis: AlignmentAxis { if case .alignment(let a) = arg.spec.type { a } else { .both } }
}

/// Segments for a few options, a menu for more (KMP `Choices`).
struct SelectControl: View {
    let options: [String]
    let selected: String
    let pick: @MainActor @Sendable (String) -> Void
    var body: some View {
        // A closure, not `pick` itself: converting the function value to Binding's
        // @isolated(any) setter crashes Swift 6.3 in IRGen.
        let binding = Binding(get: { selected }, set: { pick($0) })
        if options.count <= 3 {
            Picker("", selection: binding) { ForEach(options, id: \.self) { Text($0).tag($0) } }.pickerStyle(.segmented).labelsHidden()
        } else {
            Picker("", selection: binding) { ForEach(options, id: \.self) { Text($0).tag($0) } }.labelsHidden()
        }
    }
}

/// Slider plus exact field (KMP `RangeControl`).
struct RangeControl: View {
    let value: ArgValue
    let lo: Double, hi: Double, step: Double
    let isInteger: Bool
    let commit: (ArgValue) -> Void

    var number: Double { if case .integer(let i) = value { Double(i) } else if case .decimal(let d) = value { d } else { lo } }

    var body: some View {
        HStack {
            Slider(value: Binding(get: { number }, set: { v in commit(isInteger ? .integer(Int(v.rounded())) : .decimal(v)) }),
                   in: lo...hi, step: step)
            ValueField(value: value, isInteger: isInteger, commit: commit, invalid: { _ in }).frame(width: 64)
        }
    }
}

/// A number field that only commits parseable input; the reason for bad input is shown by the
/// validation of the arg itself (KMP `Field`).
struct ValueField: View {
    let value: ArgValue
    let isInteger: Bool
    let commit: (ArgValue) -> Void
    let invalid: (String) -> Void
    @State private var text = ""
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            TextField("", text: $text)
                .labelsHidden().monospacedDigit()
                .onSubmit(parse)
                .onAppear { text = value.displayText }
                .onChange(of: value) { _, new in text = new.displayText }
            if let problem { Text(problem).font(ManagerType.caption).foregroundStyle(ManagerColors.statusError) }
        }
    }

    private func parse() {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if isInteger, let i = Int(trimmed) { problem = nil; commit(.integer(i)) }
        else if !isInteger, let d = Double(trimmed) { problem = nil; commit(.decimal(d)) }
        else { problem = "\"\(trimmed)\" is not \(isInteger ? "an integer" : "a number")"; text = value.displayText }
    }
}

/// System color picker plus a hex field (KMP `ColorControl`).
struct ColorControl: View {
    let color: RGBAColor
    let commit: (RGBAColor) -> Void
    @State private var hex = ""
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                ColorPicker("", selection: Binding(get: { Color(color) }, set: { commit(RGBAColor(resolving: $0)) }), supportsOpacity: true)
                    .labelsHidden()
                TextField("#RRGGBB", text: $hex).font(ManagerType.code)
                    .onSubmit {
                        if let c = RGBAColor(hex: hex) { problem = nil; commit(c) } else { problem = "Not a colour"; hex = color.hex }
                    }
                    .onAppear { hex = color.hex }
                    .onChange(of: color) { _, new in hex = new.hex }
            }
            if let problem { Text(problem).font(ManagerType.caption).foregroundStyle(ManagerColors.statusError) }
        }
    }
}

/// Nine-point grid, or a row/column for one axis (KMP alignment control).
struct AlignmentControl: View {
    let value: AlignmentValue
    let axis: AlignmentAxis
    let commit: (AlignmentValue) -> Void

    var body: some View {
        let rows: [VerticalPlacement] = axis == .horizontal ? [value.vertical] : VerticalPlacement.allCases
        let cols: [HorizontalPlacement] = axis == .vertical ? [value.horizontal] : HorizontalPlacement.allCases
        Grid(horizontalSpacing: 2, verticalSpacing: 2) {
            ForEach(rows, id: \.self) { v in
                GridRow {
                    ForEach(cols, id: \.self) { h in
                        let on = value.vertical == v && value.horizontal == h
                        Button { commit(AlignmentValue(horizontal: h, vertical: v)) } label: {
                            RoundedRectangle(cornerRadius: 3).fill(on ? ManagerColors.accent : ManagerColors.fill).frame(width: 22, height: 16)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(v.rawValue) \(h.rawValue)")
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
        }
    }
}

/// Locally saved named variants of the current args, with Swift snippet export.
struct VariantsBar: View {
    let state: ManagerState
    let instance: StoryInstance
    @State private var name = ""

    var body: some View {
        let saved = state.variants[instance.id] ?? [:]
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            HStack {
                TextField("Variant name", text: $name).onSubmit(save)
                Button("Save", action: save).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("uilens.variant.save")
            }
            if !saved.isEmpty {
                ForEach(saved.keys.sorted(), id: \.self) { variant in
                    HStack {
                        Button(variant) { state.applyVariant(named: variant) }.buttonStyle(.borderless)
                        Spacer()
                        Button { copy(Snippet.swift(story: instance, values: saved[variant] ?? [:])) } label: { Image(systemName: "doc.on.doc") }
                            .buttonStyle(.borderless).help("Copy as Swift snippet")
                        Button { state.deleteVariant(named: variant) } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                    }
                }
            }
        }
        .padding(10)
    }

    private func save() { state.saveVariant(named: name); name = "" }

    private func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

/// Exports a variant as code a developer can paste; never written to source by UILens.
public enum Snippet {
    @MainActor
    public static func swift(story: StoryInstance, values: [String: ArgValue]) -> String {
        let lines = values.keys.sorted().map { key -> String in
            let literal: String = switch values[key]! {
            case .text(let s): "\"\(s.replacingOccurrences(of: "\"", with: "\\\""))\""
            case .enumCase(let c): ".\(c)"
            case .color(let c): "Color(hex: \"\(c.hex)\")"
            case .alignment(let a): ".init(horizontal: .\(a.horizontal.rawValue), vertical: .\(a.vertical.rawValue))"
            case let other: other.displayText
            }
            return "    \(key): \(literal),"
        }
        return "// \(story.registered.displayName) — \(story.id.value)\n(\n" + lines.joined(separator: "\n") + "\n)"
    }
}

extension RGBAColor {
    /// Reads the sRGB components of a SwiftUI color picked in the system picker.
    init(resolving color: Color) {
        let r = color.resolve(in: EnvironmentValues())
        self.init(red: Double(r.red), green: Double(r.green), blue: Double(r.blue), alpha: Double(r.opacity))
    }
}
