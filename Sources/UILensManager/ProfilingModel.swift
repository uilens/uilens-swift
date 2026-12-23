import Foundation
import Observation
import UILensCore
import UILensProfile
import UILensProtocol

/// What the panel's form holds. Text until a run starts, so a half-typed value is no error yet.
public struct ProfilingSetup: Hashable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case mount = "Mount", argChange = "Arg change", interaction = "Interaction", observe = "Observe"
    }
    public var kind: Kind = .mount
    public var arg = ""
    /// Comma-separated, as in `uilens profile --scenario arg-change:<arg>=<values>`.
    public var values = ""
    public var interaction = ""
    public var durationMillis = 1000
    public var warmup = 3
    public var iterations = 20
    public var timeoutSeconds = 60
    public var label = ""
    public init() {}

    public func request(_ selection: UILensProtocol.Selection, args: [ArgSpec]) throws(ProfileFileError) -> ProfileRequest {
        let text = switch kind {
        case .mount: "mount"
        case .argChange: "arg-change:\(arg)=\(values)"
        case .interaction: "interaction:\(interaction)"
        case .observe: "observe:\(durationMillis)"
        }
        let request = ProfileRequest(selection: selection, scenario: try ProfileScenario(parsing: text, args: args), warmup: warmup,
                                     iterations: iterations, timeoutMillis: min(max(timeoutSeconds, 0), 86_400) * 1000, label: label)
        if let problem = request.problem { throw ProfileFileError(problem) }
        return request
    }

    /// Values that make sense to alternate without typing; empty where only the person knows.
    public static func suggestedValues(for spec: ArgSpec) -> String {
        switch (spec.type, spec.control) {
        case (.boolean, _): "false,true"
        case (.enumeration(let options), _): options.joined(separator: ",")
        case (.integer, .range(let lo, let hi, _)):
            // The range comes from the project; Int(_:) would trap on one no Int can hold.
            if let lo = Int(exactly: lo), let hi = Int(exactly: hi) { "\(lo),\(hi)" } else { "" }
        case (.decimal, .range(let lo, let hi, _)): "\(lo),\(hi)"
        default: ""
        }
    }
}

/// State of the Profiling panel. The client outlives host relaunches: it always talks to the host
/// that is connected now.
@MainActor
@Observable
public final class ProfilingModel {
    public enum Phase: Hashable, Sendable {
        case idle
        case running(completed: Int, total: Int)
        /// Cancel was asked; the host is finishing its partial report.
        case stopping(completed: Int, total: Int)
        case ended(ProfileReport.Outcome, String?)
        /// The host process went away during the run.
        case crashed(String)

        public var isActive: Bool { switch self { case .running, .stopping: true; default: false } }
    }

    @ObservationIgnored public let client: any ProfilingClient
    /// Nil until the client was asked for the first time.
    public private(set) var readiness: ProfilingReadiness?
    public private(set) var phase = Phase.idle
    public var setup = ProfilingSetup()

    public private(set) var report: ProfileReport?
    public private(set) var summaries: [MetricSummary] = []
    /// False while the report on screen is from before the run the status speaks of.
    public private(set) var reportIsCurrent = false

    public private(set) var baseline: ProfileReport?
    public private(set) var baselineName = ""
    public private(set) var comparison: ProfileComparison?
    public private(set) var budgets: ProfileBudgets?
    public private(set) var budgetName = ""
    public private(set) var budgetResults: [BudgetResult] = []
    /// Why the setup, a file or an export did not work; cleared by the next attempt.
    public var problem: String?

    @ObservationIgnored private var run: Task<Void, Never>?
    @ObservationIgnored private let grace: Duration

    public convenience init(client: any ProfilingClient) { self.init(client: client, grace: .seconds(5)) }
    init(client: any ProfilingClient, grace: Duration) { (self.client, self.grace) = (client, grace) }

    public func refresh() async {
        let now = await client.readiness()
        // Observers redraw on every write, and the panel asks once a second.
        if now != readiness { readiness = now }
    }

    public var canStart: Bool { if case .ready = readiness { !phase.isActive } else { false } }

    public func start(_ selection: UILensProtocol.Selection, args: [ArgSpec]) {
        guard canStart else { return }
        let request: ProfileRequest
        do { request = try setup.request(selection, args: args) } catch { problem = error.message; return }
        problem = nil
        reportIsCurrent = false
        phase = .running(completed: 0, total: request.warmup + request.iterations)
        run = Task { [client, grace] in
            do throws(WireFailure) {
                let report = try await ProfileCollector.report(request, on: client, grace: grace) { await self.progress($0, $1) }
                show(report)
            } catch {
                phase = switch error.code {
                case .cancelled: .ended(.cancelled, error.message)
                case .timedOut: .ended(.timedOut, error.message)
                case .disconnected: .crashed(error.message)
                default: .ended(.failed, error.message)
                }
            }
            await refresh()
        }
    }

    /// The run ends once the host has sent what it measured, or after the grace period.
    public func cancel() {
        guard case .running(let completed, let total) = phase else { return }
        phase = .stopping(completed: completed, total: total)
        run?.cancel()
    }

    /// For tests: returns when the last started run has ended.
    func finished() async { await run?.value }

    private func progress(_ completed: Int, _ total: Int) {
        switch phase {
        case .running: phase = .running(completed: completed, total: total)
        case .stopping: phase = .stopping(completed: completed, total: total)
        default: break
        }
    }

    private func show(_ report: ProfileReport) {
        self.report = report
        summaries = report.summaries
        reportIsCurrent = true
        phase = .ended(report.outcome, report.problem)
        evaluate()
    }

    private func evaluate() {
        comparison = if let baseline, let report { ProfileComparison(baseline: baseline, candidate: report) } else { nil }
        budgetResults = if let budgets, let report { budgets.evaluate(report) } else { [] }
    }

    // MARK: Baseline, budgets, export

    public func useAsBaseline() {
        guard let report else { return }
        (baseline, baselineName) = (report, report.request.label.isEmpty ? "Run of \(report.startedAt.formatted(date: .omitted, time: .standard))" : report.request.label)
        evaluate()
    }

    public func clearBaseline() { baseline = nil; evaluate() }
    public func clearBudgets() { budgets = nil; evaluate() }

    public func loadBaseline(_ url: URL) {
        load(url) { url throws(ProfileFileError) in try ReportFile.load(url) } then: { (self.baseline, self.baselineName) = ($0, url.lastPathComponent) }
    }

    public func loadBudgets(_ url: URL) {
        load(url) { url throws(ProfileFileError) in try ProfileBudgets.load(url) } then: { (self.budgets, self.budgetName) = ($0, url.lastPathComponent) }
    }

    private func load<T>(_ url: URL, _ read: (URL) throws(ProfileFileError) -> T, then use: (T) -> Void) {
        // A file picked on iOS or in a sandbox is readable only inside this scope.
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do { use(try read(url)); problem = nil; evaluate() } catch { problem = error.message }
    }
}
