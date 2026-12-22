import Foundation
import UILensCore
import UILensProtocol

/// A limit for one statistic of one metric, for a story or for everything under a title. Separate
/// from the 100 ms render budget of the catalog's status line, which these files never change.
public struct ProfileBudget: Hashable, Sendable {
    public enum Scope: Hashable, Sendable {
        case story(StoryId)
        /// A component or a group, such as `Design System` or `Design System/Card`.
        case title(TitlePath)
    }
    public enum Statistic: String, Hashable, Sendable, Codable, CaseIterable { case p50, p95, mean, min, max }

    public var scope: Scope
    public var metric: MetricId
    public var statistic: Statistic
    /// In the unit of the metric. The highest value allowed, or the lowest for frames per second.
    public var limit: Double
    public init(scope: Scope, metric: MetricId, statistic: Statistic, limit: Double) {
        (self.scope, self.metric, self.statistic, self.limit) = (scope, metric, statistic, limit)
    }

    /// Story IDs are the slugs of the title, so a group is a prefix that ends at `/` or `--`.
    public func applies(to story: StoryId) -> Bool {
        switch scope {
        case .story(let id): return id == story
        case .title(let title):
            guard let prefix = try? title.segments.map({ try slug($0) }).joined(separator: "/") else { return false }
            return story.value.hasPrefix(prefix + "/") || story.value.hasPrefix(prefix + "--")
        }
    }
}

extension ProfileBudget: Codable {
    private enum CodingKeys: String, CodingKey { case story, title, metric, statistic, limit }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch (try c.decodeIfPresent(StoryId.self, forKey: .story), try c.decodeIfPresent(String.self, forKey: .title)) {
        case (let story?, nil): scope = .story(story)
        case (nil, let title?):
            do { scope = .title(try TitlePath.parse(title)) } catch {
                throw DecodingError.dataCorruptedError(forKey: .title, in: c, debugDescription: "\(error)")
            }
        default: throw DecodingError.dataCorrupted(.init(codingPath: c.codingPath, debugDescription: "A budget names either a story or a title"))
        }
        metric = try c.decode(MetricId.self, forKey: .metric)
        statistic = try c.decode(Statistic.self, forKey: .statistic)
        limit = try c.decode(Double.self, forKey: .limit)
        guard limit >= 0, limit.isFinite else {
            throw DecodingError.dataCorruptedError(forKey: .limit, in: c, debugDescription: "A limit is 0 or more, not \(limit)")
        }
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch scope {
        case .story(let id): try c.encode(id, forKey: .story)
        case .title(let title): try c.encode(title.description, forKey: .title)
        }
        try c.encode(metric, forKey: .metric)
        try c.encode(statistic, forKey: .statistic)
        try c.encode(limit, forKey: .limit)
    }
}

public struct BudgetResult: Hashable, Sendable {
    public enum Status: Hashable, Sendable {
        case met(Double)
        case exceeded(Double)
        /// The report has no such number. Not a pass: a budget that is never checked protects nothing.
        case notMeasured(String)
    }
    public var budget: ProfileBudget
    public var title: String
    public var unit: MetricUnit?
    public var status: Status
    public var passed: Bool { if case .met = status { true } else { false } }

    /// Such as `Mount p95 12.4 ms, limit 16.0 ms`.
    public var message: String {
        let limit = unit?.text(budget.limit) ?? String(budget.limit)
        let bound = unit == .framesPerSecond ? "at least" : "limit"
        return switch status {
        case .met(let value), .exceeded(let value): "\(title) \(budget.statistic.rawValue) \(unit?.text(value) ?? String(value)), \(bound) \(limit)"
        case .notMeasured(let reason): "\(title) \(budget.statistic.rawValue) unknown, \(bound) \(limit): \(reason)"
        }
    }
}

/// A small file of budgets, safe to commit next to `uilens.json`.
public struct ProfileBudgets: Hashable, Sendable, Codable {
    public static let schemaVersion = 1
    public static let maxBytes = 1024 * 1024
    public var schemaVersion: Int
    public var budgets: [ProfileBudget]
    public init(_ budgets: [ProfileBudget]) { (schemaVersion, self.budgets) = (Self.schemaVersion, budgets) }

    public static func load(_ url: URL) throws(ProfileFileError) -> ProfileBudgets {
        try decode(try ReportFile.read(url, limit: maxBytes), name: url.lastPathComponent)
    }

    public static func decode(_ data: Data, name: String = "The budget file") throws(ProfileFileError) -> ProfileBudgets {
        try ReportFile.requireSchema(schemaVersion, data, name: name, what: "budget file")
        do { return try JSONDecoder().decode(ProfileBudgets.self, from: data) } catch {
            throw ProfileFileError("\(name) is not a readable budget file: \(ReportFile.explain(error))")
        }
    }

    /// Every budget for the report's story, in file order. Empty when none is for it.
    public func evaluate(_ report: ProfileReport) -> [BudgetResult] {
        let summaries = report.summaries
        return budgets.filter { $0.applies(to: report.request.selection.story) }.map { budget in
            guard let summary = summaries.first(where: { $0.id == budget.metric }) else {
                return BudgetResult(budget: budget, title: budget.metric.rawValue, unit: nil, status: .notMeasured("The report has no metric \"\(budget.metric)\""))
            }
            let unit = summary.series.unit
            guard let d = summary.distribution else {
                return BudgetResult(budget: budget, title: summary.series.title, unit: unit, status: .notMeasured(summary.missing ?? "not measured"))
            }
            let value = switch budget.statistic { case .p50: d.p50; case .p95: d.p95; case .mean: d.mean; case .min: d.min; case .max: d.max }
            let met = unit == .framesPerSecond ? value >= budget.limit : value <= budget.limit
            return BudgetResult(budget: budget, title: summary.series.title, unit: unit, status: met ? .met(value) : .exceeded(value))
        }
    }
}
