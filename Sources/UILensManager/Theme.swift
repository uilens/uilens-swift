import SwiftUI
import UILensCore

/// Manager colors from UILens KMP `design/tokens.md` (light / dark). Names follow the Figma tokens.
public enum ManagerColors {
    public static let editor = dynamic(0xFFFFFF, 0x1F1F24)
    public static let chrome = dynamic(0xF4F5F7, 0x1B1D22)
    public static let textPrimary = dynamic(0x1D2129, 0xEEF2F8)
    public static let textSecondary = dynamic(0x5C6577, 0xA3ADBF)
    public static let accent = Color(rgb: 0x0873E0)
    public static let accentInk = dynamic(0x0A64C2, 0x6CB6FF)
    public static let statusError = dynamic(0xD92D42, 0xFF8E9A)
    public static let statusBusy = dynamic(0x6A5CD8, 0xBCB2FF)
    public static let statusOK = Color(rgb: 0x2E9D58)
    public static let selection = dynamicAlpha(0x007AFF, 0.20, 0x0A84FF, 0.24)
    public static let fill = dynamicAlpha(0x000000, 0.05, 0xFFFFFF, 0.06)
    public static let borderSubtle = dynamicAlpha(0x000000, 0.10, 0xFFFFFF, 0.10)

    // Fixed canvas colors: they show the story, not the manager theme.
    public static let canvasLight = Color(rgb: 0xFFFFFF)
    public static let canvasDark = Color(rgb: 0x1C1C1E)
    public static let checkerDark = Color(rgb: 0xC9CBD1)
    public static let checkerLight = Color(rgb: 0xFFFFFF)
    public static let gridLight = Color(rgb: 0x0873E0).opacity(0.30)
    public static let gridDark = Color(rgb: 0x6CB6FF).opacity(0.40)

    static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color { dynamicAlpha(light, 1, dark, 1) }

    static func dynamicAlpha(_ light: UInt32, _ la: Double, _ dark: UInt32, _ da: Double) -> Color {
        #if os(macOS)
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(rgb: dark, alpha: da) : NSColor(rgb: light, alpha: la)
        })
        #else
        Color(uiColor: UIColor { traits in traits.userInterfaceStyle == .dark ? UIColor(rgb: dark, alpha: da) : UIColor(rgb: light, alpha: la) })
        #endif
    }
}

/// Type scale from KMP `design/tokens.md`, using platform faces as the KMP code does.
public enum ManagerType {
    public static let heading = Font.system(size: 15, weight: .semibold)
    public static let callout = Font.system(size: 13, weight: .medium)
    public static let body = Font.system(size: 13)
    public static let small = Font.system(size: 12)
    public static let caption = Font.system(size: 11)
    public static let code = Font.system(size: 12, design: .monospaced)
}

extension Color {
    init(rgb: UInt32) {
        self.init(.sRGB, red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255)
    }

    public init(_ c: RGBAColor) { self.init(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: c.alpha) }
}

#if os(macOS)
extension NSColor {
    convenience init(rgb: UInt32, alpha: Double) {
        self.init(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255, blue: CGFloat(rgb & 0xFF) / 255, alpha: alpha)
    }
}
#else
extension UIColor {
    convenience init(rgb: UInt32, alpha: Double) {
        self.init(red: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255, blue: CGFloat(rgb & 0xFF) / 255, alpha: alpha)
    }
}
#endif

/// Small section title used above panels (KMP `PanelHeader`).
public struct PanelHeader<Trailing: View>: View {
    let title: String
    let trailing: Trailing
    public init(_ title: String, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.trailing = trailing()
    }
    public var body: some View {
        HStack {
            Text(title).font(ManagerType.callout).foregroundStyle(ManagerColors.textPrimary)
            Spacer()
            trailing
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
    }
}

/// Mark for a story's state in the tree and header (KMP `StateMark`).
public struct StateMark: View {
    let state: StoryState
    public init(_ state: StoryState) { self.state = state }
    public var body: some View {
        if state != .default {
            Text(state.name)
                .font(ManagerType.caption)
                .lineLimit(1).fixedSize()
                .padding(.horizontal, 5).padding(.vertical, 1)
                .foregroundStyle(color)
                .overlay(Capsule().strokeBorder(color.opacity(0.6)))
                .accessibilityLabel("State \(state.name)")
        }
    }
    var color: Color {
        switch state {
        case .loading: ManagerColors.accentInk
        case .empty: ManagerColors.textSecondary
        case .error: ManagerColors.statusError
        default: ManagerColors.statusBusy
        }
    }
}

/// A toggleable tag chip (KMP `Chip`).
public struct Chip: View {
    let title: String
    let isOn: Bool
    let action: () -> Void
    public init(_ title: String, isOn: Bool, action: @escaping () -> Void) { (self.title, self.isOn, self.action) = (title, isOn, action) }
    public var body: some View {
        Button(action: action) {
            Text(title).font(ManagerType.small).lineLimit(1).fixedSize()
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule().fill(isOn ? ManagerColors.selection : ManagerColors.fill))
                .overlay(Capsule().strokeBorder(isOn ? ManagerColors.accent : ManagerColors.borderSubtle))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Badge for the toolkit and source of a story.
public struct SourceBadge: View {
    let source: SourceKind
    public init(_ source: SourceKind) { self.source = source }
    public var body: some View {
        Text(source.displayName)
            .font(ManagerType.caption.weight(.medium))
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 4).fill(ManagerColors.fill))
            .foregroundStyle(ManagerColors.textSecondary)
    }
}
