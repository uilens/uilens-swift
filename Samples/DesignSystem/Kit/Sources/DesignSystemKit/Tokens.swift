import SwiftUI

/// Design tokens of the sample design system. The catalog shows them next to each component.
public enum DSTokens {
    public static let accent = Color(red: 0.03, green: 0.45, blue: 0.88)
    public static let danger = Color(red: 0.85, green: 0.18, blue: 0.26)
    public static let surface = Color.primary.opacity(0.06)
    public static let cornerRadius: CGFloat = 10
    public static let spacing: CGFloat = 12
    public static let titleFont = Font.system(size: 15, weight: .semibold)
    public static let bodyFont = Font.system(size: 13)

    /// Token names and values, for documentation screens.
    public static let catalog: [(name: String, value: String)] = [
        ("color/accent", "#0873E0"), ("color/danger", "#D92E42"), ("radius/control", "10 pt"),
        ("space/m", "12 pt"), ("type/title", "15 semibold"), ("type/body", "13 regular"),
    ]
}
