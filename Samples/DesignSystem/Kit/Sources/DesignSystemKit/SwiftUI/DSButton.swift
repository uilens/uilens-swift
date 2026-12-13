import SwiftUI

/// The sample design system's button.
public struct DSButton: View {
    public enum Variant: String, CaseIterable, Sendable { case primary, secondary, danger }

    let title: String
    let variant: Variant
    let isLoading: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    public init(_ title: String, variant: Variant = .primary, isLoading: Bool = false, action: @escaping () -> Void) {
        (self.title, self.variant, self.isLoading, self.action) = (title, variant, isLoading, action)
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if isLoading { ProgressView().controlSize(.small).tint(foreground) }
                Text(title).font(DSTokens.titleFont)
            }
            .padding(.horizontal, 18).padding(.vertical, 9)
            .foregroundStyle(foreground)
            .background(RoundedRectangle(cornerRadius: DSTokens.cornerRadius).fill(background))
            .overlay(RoundedRectangle(cornerRadius: DSTokens.cornerRadius).strokeBorder(variant == .secondary ? DSTokens.accent : .clear))
            .opacity(isEnabled ? 1 : 0.45)
        }
        .buttonStyle(.plain)
        .disabled(isLoading)
        .accessibilityIdentifier("ds.button")
    }

    private var background: Color {
        switch variant {
        case .primary: DSTokens.accent
        case .secondary: .clear
        case .danger: DSTokens.danger
        }
    }

    private var foreground: Color { variant == .secondary ? DSTokens.accent : .white }
}
