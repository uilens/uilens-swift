import Charts
import SwiftUI
import UILensProfile
import UILensProtocol

/// How a sample took part in the run. Told apart by shape as well as colour.
enum SampleKind: String, CaseIterable {
    case measured = "Measured", warmup = "Warm-up", cold = "Cold"

    init(_ sample: ProfileSample) { self = sample.temperature == .cold ? .cold : sample.warmup ? .warmup : .measured }

    var color: Color {
        switch self {
        case .measured: ManagerColors.dynamic(0x0A64C2, 0x3D8FE0)
        case .warmup: ManagerColors.textSecondary
        case .cold: ManagerColors.dynamic(0xC4551A, 0xE76624)
        }
    }
}

/// The mark of a kind, in the chart and in its legend: dot, ring, diamond.
struct SampleMark: View {
    let kind: SampleKind
    var size: CGFloat = 8
    var body: some View {
        switch kind {
        case .measured: Circle().fill(kind.color).frame(width: size, height: size)
        case .warmup: Circle().strokeBorder(kind.color, lineWidth: 1.5).frame(width: size, height: size)
        case .cold: Rectangle().fill(kind.color).frame(width: size * 0.8, height: size * 0.8).rotationEffect(.degrees(45))
        }
    }
}

/// Every raw sample of one metric over the iterations, with the median as a reference.
struct SampleChart: View {
    let summary: MetricSummary
    @State private var picked: Int?

    /// More dots than this are a smear in a side panel and slow to draw.
    static let limit = 240

    /// Swift Charts traps while it computes the ticks of an axis no Int can hold, and the numbers
    /// come from a host or a file.
    static func canDraw(_ samples: [ProfileSample]) -> Bool {
        samples.allSatisfy { abs($0.value) <= 1e15 && (0...1_000_000_000).contains($0.iteration) }
    }

    /// Keeps the lowest and highest sample of each bucket, so no outlier disappears.
    static func thinned(_ samples: [ProfileSample]) -> [ProfileSample] {
        guard samples.count > limit else { return samples }
        let size = Int((Double(samples.count) / Double(limit / 2)).rounded(.up))
        return stride(from: 0, to: samples.count, by: size).flatMap { start -> [ProfileSample] in
            let bucket = samples[start..<min(start + size, samples.count)]
            let low = bucket.min { $0.value < $1.value }!, high = bucket.max { $0.value < $1.value }!
            return low.iteration == high.iteration ? [low] : [low, high].sorted { $0.iteration < $1.iteration }
        }
    }

    var body: some View {
        let samples = summary.series.samples, shown = Self.thinned(samples)
        let scale = ValueScale(summary.series.unit, for: samples.map(\.value))
        let nearest = picked.flatMap { x in shown.min { abs($0.iteration - x) < abs($1.iteration - x) } }
        let kinds = SampleKind.allCases.filter { kind in shown.contains { SampleKind($0) == kind } }
        VStack(alignment: .leading, spacing: 4) {
            Chart {
                if let median = summary.distribution?.p50 {
                    RuleMark(y: .value("Median", median))
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [6, 4])).foregroundStyle(ManagerColors.textSecondary)
                }
                if let nearest {
                    RuleMark(x: .value("Iteration", nearest.iteration)).lineStyle(StrokeStyle(lineWidth: 1)).foregroundStyle(ManagerColors.borderSubtle)
                }
                // By position: a host may send the same sample twice.
                ForEach(Array(shown.enumerated()), id: \.offset) { _, sample in
                    PointMark(x: .value("Iteration", sample.iteration), y: .value(summary.series.title, sample.value))
                        .symbol { SampleMark(kind: SampleKind(sample), size: shown.count > 60 ? 4 : 8) }
                        .accessibilityLabel("Iteration \(sample.iteration), \(SampleKind(sample).rawValue)")
                        .accessibilityValue(scale.text(sample.value))
                }
            }
            // Memory moves little compared with its size; from zero every run would look flat.
            .chartYScale(domain: .automatic(includesZero: summary.series.unit != .bytes))
            .chartXSelection(value: $picked)
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine().foregroundStyle(ManagerColors.borderSubtle)
                    AxisValueLabel { if let v = value.as(Double.self) { Text(scale.number(v)).font(.system(size: 10)).monospacedDigit() } }
                }
            }
            .chartXAxis {
                AxisMarks(preset: .aligned, values: .automatic(desiredCount: 4)) { value in
                    AxisValueLabel { if let v = value.as(Int.self) { Text("\(v)").font(.system(size: 10)).monospacedDigit() } }
                }
            }
            .foregroundStyle(ManagerColors.textSecondary)
            .frame(height: 96)
            // Half of the last iteration label hangs over the plot.
            .padding(.trailing, 10)
            .accessibilityLabel("\(summary.series.title), \(samples.count) samples")
            .accessibilityIdentifier("uilens.profiling.chart.\(summary.id)")
            HStack(spacing: 10) {
                if let nearest {
                    // In place of the legend, so the layout does not jump under the pointer.
                    SampleMark(kind: SampleKind(nearest))
                    Text(scale.text(nearest.value)).fontWeight(.semibold).foregroundStyle(ManagerColors.textPrimary)
                    Text("iteration \(nearest.iteration), \(SampleKind(nearest).rawValue.lowercased())")
                } else {
                    ForEach(kinds, id: \.self) { kind in HStack(spacing: 4) { SampleMark(kind: kind); Text(kind.rawValue) } }
                    if summary.distribution != nil { Text("- - p50") }
                }
            }
            .font(ManagerType.caption).foregroundStyle(ManagerColors.textSecondary).lineLimit(1)
            if shown.count < samples.count {
                Text("Lowest and highest of every \(Int((Double(samples.count) / Double(Self.limit / 2)).rounded(.up))) samples; the export has all \(samples.count).")
                    .font(ManagerType.caption).foregroundStyle(ManagerColors.textSecondary)
            }
        }
    }
}
