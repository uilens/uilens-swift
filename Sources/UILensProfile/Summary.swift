import Foundation
import UILensProtocol

/// One metric of a report, ready to show: its numbers, or why there are none.
public struct MetricSummary: Hashable, Sendable, Identifiable {
    public var series: MetricSeries
    /// Nil whenever ``missing`` says why.
    public var distribution: Distribution?
    /// Why there is no number. Shown instead of one; a missing metric is never zero.
    public var missing: String?
    public var id: MetricId { series.metric }

    public init(_ series: MetricSeries) {
        self.series = series
        if series.availability.hasValues {
            distribution = Distribution(series.measured)
            if distribution == nil {
                missing = if series.samples.isEmpty { "The run ended before the first sample" }
                    else if series.samples.allSatisfy(\.warmup) { "The run ended during warm-up" }
                    else { "Only the cold start was measured; measure more iterations" }
            }
        } else {
            missing = series.availability.reason ?? "No reason given"
        }
    }

    /// Highest sample and change from the first to the last one, warm-up included, because memory a
    /// story takes while warming up is memory it takes. Only for the footprint itself: the change of a
    /// series that is already a peak or a change means nothing.
    public var memory: (peak: Double, delta: Double)? {
        guard series.metric.rawValue == "process.footprint", series.unit == .bytes, series.availability.hasValues, let first = series.samples.first, let last = series.samples.last,
              let peak = series.samples.map(\.value).max() else { return nil }
        return (peak, last.value - first.value)
    }
}

extension ProfileReport {
    /// A report from a file may name a metric twice; the first one counts, so IDs stay unique.
    public var summaries: [MetricSummary] {
        var seen: Set<MetricId> = []
        return series.filter { seen.insert($0.metric).inserted }.map(MetricSummary.init)
    }
}

/// The unit and number of digits that fit a set of values, so one row uses one unit.
public struct ValueScale: Hashable, Sendable {
    public let symbol: String
    let divisor: Double
    let digits: Int

    public init(_ unit: MetricUnit, for values: [Double]) {
        let largest = values.map(abs).max() ?? 0
        switch unit {
        case .milliseconds: (symbol, divisor, digits) = ("ms", 1, largest >= 1000 ? 0 : largest >= 100 ? 1 : 2)
        case .bytes:
            if largest >= 1_048_576 { (symbol, divisor, digits) = ("MB", 1_048_576, 2) }
            else if largest >= 1024 { (symbol, divisor, digits) = ("KB", 1024, 1) }
            else { (symbol, divisor, digits) = ("bytes", 1, 0) }
        case .count: (symbol, divisor, digits) = ("", 1, values.allSatisfy { $0 == $0.rounded() } ? 0 : 1)
        case .percent: (symbol, divisor, digits) = ("%", 1, 1)
        case .framesPerSecond: (symbol, divisor, digits) = ("fps", 1, 1)
        }
    }

    public func number(_ value: Double, signed: Bool = false) -> String {
        String(format: signed ? "%+.\(digits)f" : "%.\(digits)f", value / divisor)
    }
    public func text(_ value: Double, signed: Bool = false) -> String {
        symbol.isEmpty ? number(value, signed: signed) : "\(number(value, signed: signed)) \(symbol)"
    }
}

extension MetricUnit {
    public func text(_ value: Double, signed: Bool = false) -> String { ValueScale(self, for: [value]).text(value, signed: signed) }
}
