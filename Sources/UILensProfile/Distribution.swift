import Foundation

/// Summary of the measured samples of one metric.
public struct Distribution: Hashable, Sendable, Codable {
    public var count: Int
    public var min: Double, max: Double, mean: Double
    public var p50: Double, p95: Double
    /// Sample standard deviation; nil below two samples.
    public var standardDeviation: Double?
    /// p75 − p25, the spread that comparisons use: one outlier does not move it. Nil below two samples.
    public var interquartileRange: Double?

    /// Nil without samples: an absent metric has no summary, not a zero one.
    public init?(_ values: [Double]) {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        count = sorted.count
        (min, max) = (sorted[0], sorted[sorted.count - 1])
        let mean = sorted.reduce(0, +) / Double(sorted.count)
        self.mean = mean
        p50 = Self.percentile(50, ofSorted: sorted)
        p95 = Self.percentile(95, ofSorted: sorted)
        standardDeviation = sorted.count < 2 ? nil
            : (sorted.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(sorted.count - 1)).squareRoot()
        interquartileRange = sorted.count < 2 ? nil : Self.percentile(75, ofSorted: sorted) - Self.percentile(25, ofSorted: sorted)
    }

    /// Linear interpolation between closest ranks (the method of Excel's PERCENTILE.INC and NumPy's default).
    public static func percentile(_ p: Double, ofSorted values: [Double]) -> Double {
        let rank = p / 100 * Double(values.count - 1)
        let low = Int(rank.rounded(.down)), high = Int(rank.rounded(.up))
        return values[low] + (values[high] - values[low]) * (rank - Double(low))
    }
}
