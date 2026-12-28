import SwiftUI
import UILensCore
import UILensRuntime

/// Breadcrumb, state, tags, toolkit and ID of the selected story (KMP `StoryHeader`).
public struct StoryHeaderView: View {
    let story: RegisteredStory
    public init(story: RegisteredStory) { self.story = story }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // On a phone the breadcrumb, name and badges do not fit one line; stack them instead.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) { breadcrumb; name; Spacer(); badges }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) { breadcrumb }
                    HStack(spacing: 6) { name; Spacer(minLength: 4); badges }
                }
            }
            .font(ManagerType.body)
            ViewThatFits(in: .horizontal) {
                details
                ScrollView(.horizontal, showsIndicators: false) { details }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
    }

    @ViewBuilder private var breadcrumb: some View {
        ForEach(Array(story.entry.title.segments.enumerated()), id: \.offset) { _, segment in
            Text(segment).foregroundStyle(ManagerColors.textSecondary).lineLimit(1)
            Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(ManagerColors.textSecondary)
        }
    }

    @ViewBuilder private var name: some View {
        Text(story.displayName).font(ManagerType.heading).lineLimit(1)
        StateMark(story.entry.state)
    }

    @ViewBuilder private var badges: some View {
        SourceBadge(story.apple.source)
        Text(story.apple.platforms.map(\.rawValue).joined(separator: " · ")).font(ManagerType.caption)
            .foregroundStyle(ManagerColors.textSecondary).lineLimit(1).fixedSize()
    }

    private var details: some View {
        HStack(spacing: 8) {
            Text(story.id.value).font(ManagerType.code).foregroundStyle(ManagerColors.textSecondary).textSelection(.enabled)
                .lineLimit(1).fixedSize()
                .accessibilityIdentifier("uilens.header.id")
            if let resource = story.apple.resource {
                Label(resource, systemImage: "doc").font(ManagerType.caption).foregroundStyle(ManagerColors.textSecondary).fixedSize()
            }
            if let viewport = story.entry.viewport {
                Label(viewport.description, systemImage: "rectangle.dashed").font(ManagerType.caption).foregroundStyle(ManagerColors.textSecondary).fixedSize()
            }
            ForEach(story.entry.tags, id: \.self) { Text("#\($0)").font(ManagerType.caption).foregroundStyle(ManagerColors.accentInk).fixedSize() }
        }
    }
}

/// Background, grid, position, zoom and environment controls (KMP `CanvasToolbar`).
public struct CanvasToolbarView: View {
    @Bindable var state: ManagerState
    let id: StoryId
    @State private var hex = ""
    public init(state: ManagerState, id: StoryId) { (self.state, self.id) = (state, id) }

    public var body: some View {
        // A phone is narrower than the toolbar; scrolling keeps every tool reachable there.
        ViewThatFits(in: .horizontal) {
            row
            ScrollView(.horizontal, showsIndicators: false) { row }
        }
    }

    private var row: some View {
        let s = state.settings(for: id)
        return HStack(spacing: 10) {
            Picker("Background", selection: binding(\.background)) {
                Image(systemName: "sun.max").tag(CanvasBackground.light).help("Light")
                Image(systemName: "moon").tag(CanvasBackground.dark).help("Dark")
                Image(systemName: "checkerboard.rectangle").tag(CanvasBackground.checkerboard).help("Checkerboard")
                Image(systemName: "paintpalette").tag(CanvasBackground.custom).help("Custom")
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            if s.background == .custom {
                TextField("AARRGGBB", text: $hex).frame(width: 80).font(ManagerType.code)
                    .onSubmit {
                        if let c = RGBAColor(hex: hex) {
                            state.update(id) { $0.custom = Int32(bitPattern: c.argb) }
                        } else { state.note("Not a colour: \(hex)") }
                    }
                    .onAppear { hex = s.customColor.hex }
            }
            Divider().frame(height: 16)
            Toggle(isOn: binding(\.grid)) { Image(systemName: "grid") }.toggleStyle(.button).help("Grid")
            if s.grid {
                Picker("Step", selection: binding(\.gridStep)) {
                    ForEach(CanvasSettings.gridSteps, id: \.self) { Text("\($0)").tag($0) }
                }.labelsHidden().fixedSize()
            }
            Picker("Position", selection: binding(\.position)) {
                ForEach(CanvasPosition.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().fixedSize().help("Position on the canvas")
            Spacer()
            ZoomControls(state: state, id: id)
            Divider().frame(height: 16)
            EnvironmentMenu(state: state)
            Button { state.current?.remount() } label: { Image(systemName: "arrow.counterclockwise") }
                .help("New instance: make the view or controller again with the current args")
                .accessibilityIdentifier("uilens.remount")
        }
        .controlSize(.small)
        .padding(.horizontal, 12).padding(.vertical, 6)
    }

    private func binding<V>(_ key: WritableKeyPath<CanvasSettings, V>) -> Binding<V> {
        Binding(get: { state.settings(for: id)[keyPath: key] }, set: { v in state.update(id) { $0[keyPath: key] = v } })
    }
}

struct ZoomControls: View {
    let state: ManagerState
    let id: StoryId

    var body: some View {
        let s = state.settings(for: id)
        let viewport = state.registry.story(id)?.entry.viewport
        let mode = s.zoomMode(for: viewport)
        HStack(spacing: 2) {
            Button { step(-1) } label: { Image(systemName: "minus.magnifyingglass") }.help("Zoom out")
            Button { state.update(id) { $0.zoom = 100; $0.zoomMode = .percent; $0.panX = 0; $0.panY = 0 } } label: {
                Text(mode == .percent ? "\(s.zoom)%" : mode.rawValue).monospacedDigit().frame(minWidth: 44)
            }
            .help("Reset to 100%")
            .accessibilityIdentifier("uilens.zoom.reset")
            Button { step(1) } label: { Image(systemName: "plus.magnifyingglass") }.help("Zoom in")
            Button("Fit") { state.update(id) { $0.zoomMode = .fit; $0.panX = 0; $0.panY = 0 } }
                .help("Fit the story in the canvas")
            Button("1:1 px") { state.update(id) { $0.zoomMode = .pixels; $0.panX = 0; $0.panY = 0 } }
                .help("One rendered pixel on one physical display pixel")
                .accessibilityIdentifier("uilens.zoom.pixels")
        }
    }

    private func step(_ direction: Int) {
        state.update(id) { s in
            let steps = CanvasSettings.zoomSteps
            let i = steps.firstIndex(of: s.zoom) ?? steps.firstIndex(of: 100)!
            s.zoom = steps[min(max(i + direction, 0), steps.count - 1)]
            s.zoomMode = .percent
        }
    }
}

/// Appearance, locale, direction, Dynamic Type and motion for the story (not the manager).
struct EnvironmentMenu: View {
    @Bindable var state: ManagerState

    var body: some View {
        Picker("Appearance", selection: $state.environment.appearance) {
            Image(systemName: "circle.lefthalf.filled").tag(StoryEnvironment.Appearance.system).help("Match the canvas background")
            Image(systemName: "sun.max.fill").tag(StoryEnvironment.Appearance.light).help("Light")
            Image(systemName: "moon.fill").tag(StoryEnvironment.Appearance.dark).help("Dark")
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .accessibilityIdentifier("uilens.appearance")
        Menu {
            Toggle("Right to left", isOn: $state.environment.rightToLeft)
            Toggle("Reduce Motion", isOn: $state.environment.reduceMotion)
            Picker("Locale", selection: $state.environment.localeIdentifier) {
                ForEach(["en_US", "de_DE", "ru_RU", "ja_JP", "ar_SA", "he_IL"], id: \.self) { Text($0).tag($0) }
            }
            Picker("Dynamic Type", selection: $state.environment.dynamicTypeSize) {
                ForEach(DynamicTypeSize.names, id: \.0) { Text($0.0).tag($0.0) }
            }
        } label: { Image(systemName: "globe") }
        .fixedSize()
        .help("Story environment")
    }
}

/// The canvas: background, grid, the hosted story, zoom and pan (KMP `Canvas`). Zoom and pan are
/// manager view state applied around the host, so they never reach the story's layout or args.
public struct CanvasView: View {
    let state: ManagerState
    let instance: StoryInstance
    @Environment(\.displayScale) private var backingScale
    @State private var contentSize = CGSize(width: 1, height: 1)
    @State private var drag = CGSize.zero
    @State private var pinch: CGFloat = 1

    public init(state: ManagerState, instance: StoryInstance) { (self.state, self.instance) = (state, instance) }

    public var body: some View {
        let settings = state.settings(for: instance.id)
        let viewport = instance.registered.entry.viewport
        GeometryReader { geo in
            let scale = Self.scale(settings: settings, viewport: viewport, content: contentSize, canvas: geo.size, backingScale: backingScale) * pinch
            ZStack(alignment: settings.position.alignment) {
                background(settings)
                if settings.grid { GridView(step: CGFloat(settings.gridStep) * scale, dark: isDark(settings)) }
                hosted(viewport)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { contentSize = $0 }
                    .scaleEffect(scale, anchor: settings.position.unitPoint)
                    .offset(x: settings.panX + drag.width, y: settings.panY + drag.height)
                    .padding(settings.position == .center ? 0 : 24)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .contentShape(Rectangle())
            .modifier(PanGesture(drag: $drag) { delta in
                state.update(instance.id) { $0.panX += delta.width; $0.panY += delta.height }
            })
            .simultaneousGesture(MagnifyGesture()
                .onChanged { pinch = $0.magnification }
                .onEnded { value in
                    let base = Self.scale(settings: settings, viewport: viewport, content: contentSize, canvas: geo.size, backingScale: backingScale)
                    state.update(instance.id) { $0.zoom = min(max(Int((base * value.magnification * 100).rounded()), 10), 800); $0.zoomMode = .percent }
                    pinch = 1
                })
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { state.canvasFrame = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("uilens.canvas")
    }

    @ViewBuilder private func hosted(_ viewport: Viewport?) -> some View {
        if let viewport {
            StoryHostView(instance: instance)
                .frame(width: CGFloat(viewport.width), height: CGFloat(viewport.height))
                .clipped()
                .overlay(Rectangle().strokeBorder(ManagerColors.borderSubtle))
        } else {
            StoryHostView(instance: instance).fixedSize()
        }
    }

    /// Display scale for a mode. Pixels maps one rendered pixel (points × render scale) onto one
    /// physical backing pixel, so it depends on both the story's render density and the display.
    public static func scale(settings: CanvasSettings, viewport: Viewport?, content: CGSize, canvas: CGSize, backingScale: CGFloat) -> CGFloat {
        switch settings.zoomMode(for: viewport) {
        case .percent:
            return CGFloat(settings.zoom) / 100
        case .pixels:
            let renderScale = viewport.map { CGFloat($0.density) } ?? backingScale
            return renderScale / max(backingScale, 1)
        case .fit:
            let size = viewport.map { CGSize(width: $0.width, height: $0.height) } ?? content
            guard size.width > 0, size.height > 0 else { return 1 }
            return min((canvas.width - 32) / size.width, (canvas.height - 32) / size.height, 4)
        }
    }

    private func isDark(_ s: CanvasSettings) -> Bool {
        switch s.background {
        case .dark: true
        case .custom: s.customColor.luminance < 0.5
        default: false
        }
    }

    @ViewBuilder private func background(_ s: CanvasSettings) -> some View {
        switch s.background {
        case .light: ManagerColors.canvasLight
        case .dark: ManagerColors.canvasDark
        case .checkerboard: CheckerboardView()
        case .custom: Color(s.customColor)
        }
    }
}

/// 11 pt checkerboard, C9CBD1 on white (KMP canvas token).
public struct CheckerboardView: View {
    public init() {}
    public var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(ManagerColors.checkerLight))
            let tile: CGFloat = 11
            var path = Path()
            for row in 0..<Int(size.height / tile) + 1 {
                for col in 0..<Int(size.width / tile) + 1 where (row + col) % 2 == 0 {
                    path.addRect(CGRect(x: CGFloat(col) * tile, y: CGFloat(row) * tile, width: tile, height: tile))
                }
            }
            ctx.fill(path, with: .color(ManagerColors.checkerDark))
        }
    }
}

struct GridView: View {
    let step: CGFloat
    let dark: Bool
    var body: some View {
        Canvas { ctx, size in
            guard step >= 2 else { return }
            var path = Path()
            var x: CGFloat = 0
            while x <= size.width { path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: size.height)); x += step }
            var y: CGFloat = 0
            while y <= size.height { path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: size.width, y: y)); y += step }
            ctx.stroke(path, with: .color(dark ? ManagerColors.gridDark : ManagerColors.gridLight), lineWidth: 0.5)
        }
        .allowsHitTesting(false)
    }
}

extension CanvasPosition {
    var alignment: Alignment {
        switch self {
        case .center: .center
        case .left: .leading
        case .right: .trailing
        case .top: .top
        case .bottom: .bottom
        }
    }
    var unitPoint: UnitPoint {
        switch self {
        case .center: .center
        case .left: .leading
        case .right: .trailing
        case .top: .top
        case .bottom: .bottom
        }
    }
}

extension RGBAColor {
    public var luminance: Double { 0.2126 * red + 0.7152 * green + 0.0722 * blue }
    /// ARGB packing used by KMP's custom background.
    var argb: UInt32 {
        func byte(_ v: Double) -> UInt32 { UInt32((v * 255).rounded()) }
        return byte(alpha) << 24 | byte(red) << 16 | byte(green) << 8 | byte(blue)
    }
}

/// Option-drag pans the canvas on macOS. iOS has no modifier keys and a plain drag would steal
/// touches from the story's own controls, so there the canvas pans only through zoom position.
private struct PanGesture: ViewModifier {
    @Binding var drag: CGSize
    let commit: (CGSize) -> Void

    func body(content: Content) -> some View {
        #if os(macOS)
        content.gesture(DragGesture(minimumDistance: 4, coordinateSpace: .local)
            .modifiers(.option)
            .onChanged { drag = $0.translation }
            .onEnded { value in
                commit(value.translation)
                drag = .zero
            })
        #else
        content
        #endif
    }
}
