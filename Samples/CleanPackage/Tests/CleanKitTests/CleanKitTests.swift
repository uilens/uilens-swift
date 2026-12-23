import AppKit
import Testing
@testable import CleanKit

@MainActor @Suite struct CleanKitTests {
    @Test func discountIsLimited() {
        #expect(PriceTag(title: "Lamp", price: 80, discount: 25).discounted == 60)
        #expect(PriceTag(title: "Lamp", price: 80, discount: 140).discounted == 0)
    }

    @Test func meterWarnsAboveItsLevel() {
        let meter = MeterView()
        meter.value = 7
        #expect(meter.value == 1)
        #expect(meter.barColor == .systemRed)
    }
}
