import SwiftUI

/// A product name with its price; a discounted price is shown next to the original one.
public struct PriceTag: View {
    let title: String
    let price: Decimal
    let discount: Int
    let currency: String

    /// - Parameter discount: Percent, limited to 0–100.
    public init(title: String, price: Decimal, discount: Int = 0, currency: String = "EUR") {
        (self.title, self.price, self.currency) = (title, price, currency)
        self.discount = min(max(discount, 0), 100)
    }

    var discounted: Decimal { price * Decimal(100 - discount) / 100 }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            HStack(spacing: 8) {
                Text(discounted, format: .currency(code: currency)).font(.title2.bold())
                if discount > 0 {
                    Text(price, format: .currency(code: currency)).strikethrough().foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }
}
