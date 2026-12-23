import Foundation
import UILensCore
import UILensProtocol

/// A condition that differs between two runs, so their numbers may differ for that reason alone.
public struct ComparabilityWarning: Hashable, Sendable, Identifiable {
    public var what: String
    public var baseline: String
    public var candidate: String
    public var id: String { what }
    public var message: String { "\(what): \(baseline) → \(candidate)" }
}

/// How the median of one metric moved from the baseline to the candidate.
public struct MetricChange: Hashable, Sendable, Identifiable {
    public enum Verdict: Hashable, Sendable {
        /// |change of the median| is larger than the interquartile range of both runs.
        case beyondSpread
        case withinSpread
        /// No verdict, and why.
        case unknown(String)
    }
    public var metric: MetricId
    public var title: String
    public var unit: MetricUnit
    public var baseline: Distribution?
    public var candidate: Distribution?
    /// Candidate median − baseline median.
    public var change: Double?
    /// Nil also when the baseline median is 0, where a percentage means nothing.
    public var percent: Double?
    public var verdict: Verdict
    public var id: MetricId { metric }
}

/// Two reports side by side. A hint for a person, not a significance test: the rule is written in
/// `docs/profiling.md`.
public struct ProfileComparison: Hashable, Sendable {
    /// Quartiles of fewer samples say nothing about the spread.
    public static let minimumSamples = 5

    public var warnings: [ComparabilityWarning]
    public var changes: [MetricChange]

    public init(baseline: ProfileReport, candidate: ProfileReport) {
        warnings = Self.warnings(baseline, candidate)
        let old = Dictionary(uniqueKeysWithValues: baseline.summaries.map { ($0.id, $0) })
        let new = candidate.summaries
        let added = Set(new.map(\.id))
        changes = new.map { Self.change(old[$0.id], $0) }
            + baseline.summaries.filter { !added.contains($0.id) }.map { Self.change($0, nil) }
    }

    private static func change(_ old: MetricSummary?, _ new: MetricSummary?) -> MetricChange {
        let shown = (new ?? old)!.series
        var out = MetricChange(metric: shown.metric, title: shown.title, unit: shown.unit,
                               baseline: old?.distribution, candidate: new?.distribution, verdict: .unknown(""))
        guard let old else { out.verdict = .unknown("The baseline has no such metric"); return out }
        guard let new else { out.verdict = .unknown("The new run has no such metric"); return out }
        guard let a = old.distribution else { out.verdict = .unknown("Baseline: \(old.missing ?? "not measured")"); return out }
        guard let b = new.distribution else { out.verdict = .unknown("New run: \(new.missing ?? "not measured")"); return out }
        guard old.series.unit == new.series.unit, old.series.definition == new.series.definition else {
            // Numbers of two different quantities have no difference.
            out.verdict = .unknown("The metric is defined differently in the two reports")
            return out
        }
        let change = b.p50 - a.p50
        out.change = change
        out.percent = a.p50 == 0 ? nil : change / abs(a.p50) * 100
        guard min(a.count, b.count) >= minimumSamples, let spreadA = a.interquartileRange, let spreadB = b.interquartileRange else {
            out.verdict = .unknown("Fewer than \(minimumSamples) measured samples")
            return out
        }
        out.verdict = abs(change) > max(spreadA, spreadB) ? .beyondSpread : .withinSpread
        return out
    }

    static func warnings(_ a: ProfileReport, _ b: ProfileReport) -> [ComparabilityWarning] {
        var out: [ComparabilityWarning] = []
        func check(_ what: String, _ value: (ProfileReport) -> String) {
            let (old, new) = (value(a), value(b))
            if old != new { out.append(ComparabilityWarning(what: what, baseline: old, candidate: new)) }
        }
        check("Story") { $0.request.selection.story.value }
        check("Args") { Self.describe($0.request.selection.args) }
        check("Environment") { Self.describe($0.request.selection.environment) }
        check("Scenario") { $0.request.scenario.summary }
        check("Warm-up") { "\($0.request.warmup)" }
        // The name of the executable, not its path: a second checkout of the same target compares.
        check("Target") { "\($0.context.process.title) (\(($0.context.process.executable as NSString).lastPathComponent))" }
        check("Platform") { $0.context.process.platform.rawValue }
        check("OS version") { $0.context.process.osVersion }
        check("Device") { $0.context.process.device }
        check("Configuration") { $0.context.process.configuration.rawValue }
        check("UILens version") { $0.context.sdkVersion }
        check("Protocol") { $0.context.protocolVersion.description }
        check("Toolchain") { $0.context.toolchain ?? "not recorded" }
        check("Outcome") { $0.outcome.rawValue }
        // Equal, but not known to be equal.
        if a.context.toolchain == nil, b.context.toolchain == nil {
            out.append(ComparabilityWarning(what: "Toolchain", baseline: "not recorded", candidate: "not recorded"))
        }
        if a.outcome != .completed, a.outcome == b.outcome {
            out.append(ComparabilityWarning(what: "Outcome", baseline: a.outcome.rawValue, candidate: b.outcome.rawValue))
        }
        return out
    }

    private static func describe(_ args: [String: ArgValue]) -> String {
        args.isEmpty ? "defaults" : args.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.displayText)" }.joined(separator: ", ")
    }
    private static func describe(_ e: StoryEnvironment) -> String {
        [e.appearance.rawValue, e.localeIdentifier, e.dynamicTypeSize, e.rightToLeft ? "right to left" : nil, e.reduceMotion ? "reduced motion" : nil,
         "clock \(Int(e.now.timeIntervalSince1970))"].compactMap { $0 }.joined(separator: ", ")
    }
}
