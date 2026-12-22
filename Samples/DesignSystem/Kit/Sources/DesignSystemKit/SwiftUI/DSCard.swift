import SwiftUI

/// A content card with an icon, title, body and optional badge.
public struct DSCard: View {
    let title: String
    let message: String
    let symbol: String
    let accent: Color
    let badge: String?
    let alignment: HorizontalAlignment

    public init(title: String, message: String, symbol: String = "star.fill", accent: Color = DSTokens.accent,
                badge: String? = nil, alignment: HorizontalAlignment = .leading) {
        (self.title, self.message, self.symbol, self.accent, self.badge, self.alignment) = (title, message, symbol, accent, badge, alignment)
    }

    public var body: some View {
        VStack(alignment: alignment, spacing: 8) {
            HStack {
                Image(systemName: symbol).foregroundStyle(accent).font(.system(size: 20))
                if let badge {
                    Text(badge).font(.caption.bold()).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(accent.opacity(0.15))).foregroundStyle(accent)
                }
            }
            Text(title).font(DSTokens.titleFont)
            Text(message).font(DSTokens.bodyFont).foregroundStyle(.secondary)
        }
        .padding(DSTokens.spacing + 4)
        .frame(width: 280, alignment: Alignment(horizontal: alignment, vertical: .center))
        .background(RoundedRectangle(cornerRadius: DSTokens.cornerRadius).fill(DSTokens.surface))
    }
}
