import Foundation
import UILensCore

/// What a profile run does to the story.
public enum ProfileScenario: Hashable, Sendable {
    /// Creates, shows and tears down the story once per iteration.
    case mount
    /// Alternates one arg between the given values, one change per iteration.
    case argChange(arg: String, values: [ArgValue])
    /// Calls a named interaction the story declares.
    case interaction(name: String)
    /// Leaves the mounted story alone for `durationMillis` per iteration and watches its frames.
    case observe(durationMillis: Int)

    public var name: String {
        switch self {
        case .mount: "mount"
        case .argChange: "arg-change"
        case .interaction: "interaction"
        case .observe: "observe"
        }
    }
}

extension ProfileScenario: Codable {
    private enum CodingKeys: String, CodingKey { case type, arg, values, name, durationMillis }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "mount": self = .mount
        case "arg-change": self = .argChange(arg: try c.decode(String.self, forKey: .arg), values: try c.decode([ArgValue].self, forKey: .values))
        case "interaction": self = .interaction(name: try c.decode(String.self, forKey: .name))
        case "observe": self = .observe(durationMillis: try c.decode(Int.self, forKey: .durationMillis))
        case let other: throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "Unknown profile scenario \"\(other)\"")
        }
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .type)
        switch self {
        case .mount: break
        case .argChange(let arg, let values): try c.encode(arg, forKey: .arg); try c.encode(values, forKey: .values)
        case .interaction(let name): try c.encode(name, forKey: .name)
        case .observe(let millis): try c.encode(millis, forKey: .durationMillis)
        }
    }
}

public struct ProfileRequest: Hashable, Sendable, Codable {
    public static let maxIterations = 10_000
    public var selection: Selection
    public var scenario: ProfileScenario
    /// Iterations run first and kept in the report, marked `warmup` and left out of the summary.
    public var warmup: Int
    public var iterations: Int
    public var timeoutMillis: Int
    /// A name for this run in comparisons; free text.
    public var label: String

    public init(selection: Selection, scenario: ProfileScenario = .mount, warmup: Int = 3, iterations: Int = 20,
                timeoutMillis: Int = 60_000, label: String = "") {
        (self.selection, self.scenario, self.warmup, self.iterations) = (selection, scenario, warmup, iterations)
        (self.timeoutMillis, self.label) = (timeoutMillis, label)
    }

    /// Why this request cannot run, or nil.
    public var problem: String? {
        guard (1...Self.maxIterations).contains(iterations) else { return "Iterations must be 1 to \(Self.maxIterations), not \(iterations)" }
        guard (0...Self.maxIterations).contains(warmup) else { return "Warm-up must be 0 to \(Self.maxIterations), not \(warmup)" }
        guard timeoutMillis > 0 else { return "The timeout must be above 0 ms" }
        if case .argChange(_, let values) = scenario, Set(values).count < 2 { return "An arg change needs at least two different values" }
        if case .observe(let millis) = scenario, millis <= 0 { return "The observed duration must be above 0 ms" }
        return nil
    }
}

public enum MetricUnit: String, Hashable, Sendable, Codable {
    case milliseconds = "ms"
    case bytes
    case count
    case percent = "%"
    case framesPerSecond = "fps"
}

/// Identifies a metric in reports, budgets and comparisons. An open set, like ``Capability``.
public struct MetricId: RawRepresentable, Hashable, Sendable, Codable, Comparable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(from decoder: any Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }
    public func encode(to encoder: any Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(rawValue) }
    public var description: String { rawValue }
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

/// The metrics a host reports. Exact definitions: `docs/profiling.md`.
extension MetricId {
    public static let mountCreate = MetricId(rawValue: "mount.create")
    public static let mountLayout = MetricId(rawValue: "mount.layout")
    public static let mountCommit = MetricId(rawValue: "mount.commit")
    public static let mountFrame = MetricId(rawValue: "mount.frame")
    public static let mountReady = MetricId(rawValue: "mount.ready")
    public static let mountTeardown = MetricId(rawValue: "mount.teardown")
    public static let updateHandler = MetricId(rawValue: "update.handler")
    public static let updateLayout = MetricId(rawValue: "update.layout")
    public static let updateCommit = MetricId(rawValue: "update.commit")
    public static let updateFrame = MetricId(rawValue: "update.frame")
    public static let frameInterval = MetricId(rawValue: "frames.interval")
    public static let frameRate = MetricId(rawValue: "frames.rate")
    public static let framesDropped = MetricId(rawValue: "frames.dropped")
    public static let frameHitch = MetricId(rawValue: "frames.hitch")
    public static let mainLongestTurn = MetricId(rawValue: "main.longest-turn")
    public static let mainBusy = MetricId(rawValue: "main.busy")
    public static let mainStalls = MetricId(rawValue: "main.stalls")
    public static let processCPU = MetricId(rawValue: "process.cpu")
    public static let processFootprint = MetricId(rawValue: "process.footprint")
    public static let processFootprintPeak = MetricId(rawValue: "process.footprint.peak")
    public static let processFootprintDelta = MetricId(rawValue: "process.footprint.delta")
    public static let layoutPasses = MetricId(rawValue: "layout.passes")
    public static let displayPasses = MetricId(rawValue: "display.passes")
    public static let bodyEvaluations = MetricId(rawValue: "swiftui.body")
}

/// How far a number can be trusted. Absence is stated, never written as zero.
public enum Availability: Hashable, Sendable {
    case measured
    /// Derived from something close to the real quantity; the reason says what.
    case estimated(String)
    /// This host, OS or toolkit cannot observe it.
    case unsupported(String)
    /// It could be observed here, but this run did not.
    case unavailable(String)

    public var reason: String? {
        switch self {
        case .measured: nil
        case .estimated(let r), .unsupported(let r), .unavailable(let r): r
        }
    }
    public var hasValues: Bool {
        switch self { case .measured, .estimated: true; default: false }
    }
}

extension Availability: Codable {
    private enum CodingKeys: String, CodingKey { case state, reason }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func reason() throws -> String { try c.decode(String.self, forKey: .reason) }
        switch try c.decode(String.self, forKey: .state) {
        case "measured": self = .measured
        case "estimated": self = .estimated(try reason())
        case "unsupported": self = .unsupported(try reason())
        case "unavailable": self = .unavailable(try reason())
        case let other: throw DecodingError.dataCorruptedError(forKey: .state, in: c, debugDescription: "Unknown availability \"\(other)\"")
        }
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        let state = switch self { case .measured: "measured"; case .estimated: "estimated"; case .unsupported: "unsupported"; case .unavailable: "unavailable" }
        try c.encode(state, forKey: .state)
        try c.encodeIfPresent(reason, forKey: .reason)
    }
}

public struct ProfileSample: Hashable, Sendable, Codable {
    public enum Temperature: String, Hashable, Sendable, Codable {
        /// The first iteration after the host process started and mounted nothing of this story yet.
        case cold
        case warm
    }
    /// Counts warm-up and measured iterations together, from 0.
    public var iteration: Int
    public var temperature: Temperature
    public var warmup: Bool
    public var value: Double
    public init(iteration: Int, temperature: Temperature, warmup: Bool, value: Double) {
        (self.iteration, self.temperature, self.warmup, self.value) = (iteration, temperature, warmup, value)
    }
}

/// Every raw sample of one metric, with what the metric means in this run.
public struct MetricSeries: Hashable, Sendable, Codable {
    public var metric: MetricId
    public var title: String
    public var unit: MetricUnit
    /// Where the interval starts and ends, or what is counted, and by which API.
    public var definition: String
    public var availability: Availability
    public var samples: [ProfileSample]

    public init(metric: MetricId, title: String, unit: MetricUnit, definition: String, availability: Availability, samples: [ProfileSample] = []) {
        (self.metric, self.title, self.unit, self.definition) = (metric, title, unit, definition)
        (self.availability, self.samples) = (availability, samples)
    }

    /// The values a summary is made of: measured warm iterations only. Without a warm-up the first
    /// measured one may be the cold start, which would decide the maximum by itself.
    public var measured: [Double] { samples.filter { !$0.warmup && $0.temperature == .warm }.map(\.value) }
}

/// Something with a start and a length on the run's timeline, such as a main-thread stall.
public struct ProfileSpan: Hashable, Sendable, Codable {
    public var name: String
    public var iteration: Int
    /// Milliseconds since the run started, on the host's monotonic clock.
    public var startMillis: Double
    public var durationMillis: Double
    public init(name: String, iteration: Int, startMillis: Double, durationMillis: Double) {
        (self.name, self.iteration, self.startMillis, self.durationMillis) = (name, iteration, startMillis, durationMillis)
    }
}

/// What a comparison must match before two reports may be called comparable.
public struct ProfileContext: Hashable, Sendable, Codable {
    public var process: HostProcess
    public var sdkVersion: String
    public var protocolVersion: ProtocolVersion
    /// From the desktop or CLI that built the host; nil when it did not say.
    public var toolchain: String?
    public var commit: String?
    public init(process: HostProcess, sdkVersion: String = UILensVersion.current, protocolVersion: ProtocolVersion = .current,
                toolchain: String? = nil, commit: String? = nil) {
        (self.process, self.sdkVersion, self.protocolVersion, self.toolchain, self.commit) = (process, sdkVersion, protocolVersion, toolchain, commit)
    }
}

/// A finished run with every raw sample, so any summary can be recomputed.
public struct ProfileReport: Hashable, Sendable, Codable {
    public static let schemaVersion = 1
    /// The host ends a run that would grow past this, so that a report fits one wire frame.
    public static let maxSamples = 120_000
    public enum Outcome: String, Hashable, Sendable, Codable { case completed, cancelled, timedOut = "timed-out", failed }

    public var schemaVersion: Int
    public var outcome: Outcome
    /// Why the run did not complete.
    public var problem: String?
    public var startedAt: Date
    public var durationMillis: Double
    public var request: ProfileRequest
    public var context: ProfileContext
    public var series: [MetricSeries]
    public var spans: [ProfileSpan]

    public init(outcome: Outcome, problem: String? = nil, startedAt: Date, durationMillis: Double, request: ProfileRequest,
                context: ProfileContext, series: [MetricSeries], spans: [ProfileSpan] = []) {
        schemaVersion = Self.schemaVersion
        (self.outcome, self.problem, self.startedAt, self.durationMillis) = (outcome, problem, startedAt, durationMillis)
        (self.request, self.context, self.series, self.spans) = (request, context, series, spans)
    }
}

/// Progress of a running profile. The run ends with `finished`, also when it was cancelled.
public enum ProfileEvent: Hashable, Sendable {
    case progress(completed: Int, total: Int)
    case finished(ProfileReport)
}

extension ProfileEvent: Codable {
    private enum CodingKeys: String, CodingKey { case type, completed, total, report }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "progress": self = .progress(completed: try c.decode(Int.self, forKey: .completed), total: try c.decode(Int.self, forKey: .total))
        case "finished": self = .finished(try c.decode(ProfileReport.self, forKey: .report))
        case let other: throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "Unknown profile event \"\(other)\"")
        }
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .progress(let completed, let total):
            try c.encode("progress", forKey: .type); try c.encode(completed, forKey: .completed); try c.encode(total, forKey: .total)
        case .finished(let report):
            try c.encode("finished", forKey: .type); try c.encode(report, forKey: .report)
        }
    }
}

/// Runs profiles on whatever host is connected. The panel and the CLI know only this.
public protocol ProfilingClient: Sendable {
    func readiness() async -> ProfilingReadiness
    /// Events until `finished`. Ending the iteration early cancels the run in the host. Throws
    /// ``WireFailure`` when the host refuses, crashes or disconnects.
    func profile(_ request: ProfileRequest) -> AsyncThrowingStream<ProfileEvent, any Error>
    /// Asks the host to stop the running profile, which then still sends `finished` with what it
    /// has measured. Without this a cancelled run would have no report.
    func cancel() async
}

extension ProfilingClient {
    public func cancel() async {}
}

public enum ProfilingReadiness: Hashable, Sendable {
    case ready(HostProcess)
    case noHost
    case unsupported(String)
}
