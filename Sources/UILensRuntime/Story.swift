import Foundation
import Observation
import SwiftUI
import UILensCore

/// A type that declares the stories of one component, like a KMP `Meta` object.
@MainActor
public protocol UILensStoriesType {
    /// Catalog path, `Group/Subgroup/Component`. Story IDs derive from it.
    static var title: String { get }
    static var tags: [String] { get }
    @StoryBuilder static var stories: [Story] { get }
}

extension UILensStoriesType {
    public static var tags: [String] { [] }
}

@resultBuilder
public enum StoryBuilder {
    public static func buildExpression(_ story: Story) -> [Story] { [story] }
    public static func buildBlock(_ parts: [Story]...) -> [Story] { parts.flatMap { $0 } }
    public static func buildOptional(_ part: [Story]?) -> [Story] { part ?? [] }
    public static func buildEither(first: [Story]) -> [Story] { first }
    public static func buildEither(second: [Story]) -> [Story] { second }
    public static func buildArray(_ parts: [[Story]]) -> [Story] { parts.flatMap { $0 } }
    public static func buildLimitedAvailability(_ part: [Story]) -> [Story] { part }
}

/// One story: a name, a state and a body that declares args and returns the content to host.
/// The body only captures closures; no view is created until a host mounts the content, so
/// the registry can run it to collect arg declarations (KMP's dry run) cheaply.
public struct Story {
    public let name: String
    public let label: String?
    public let state: String
    public let tags: [String]
    public let viewport: Viewport?
    let body: @MainActor (StoryScope) throws -> any StoryContent

    public init(_ name: String, state: String = "default", tags: [String] = [], label: String? = nil,
                viewport: Viewport? = nil, body: @escaping @MainActor (StoryScope) throws -> any StoryContent) {
        (self.name, self.state, self.tags, self.label, self.viewport, self.body) = (name, state, tags, label, viewport, body)
    }
}

/// What a story body returns: something a native host can mount.
@MainActor
public protocol StoryContent {
    var source: SourceKind { get }
    var platforms: [ApplePlatform] { get }
    /// The bundled resource this content loads, if any; shown in the header and the index.
    var resource: String? { get }
    func host(_ instance: StoryInstance) -> AnyView
}

extension StoryContent {
    public var resource: String? { nil }
}

/// A story the catalog knows about but cannot mount on this host, e.g. a UIKit story in the
/// macOS catalog. It is listed with an explicit "unsupported on this host" state.
public struct UnsupportedContent: StoryContent {
    public let source: SourceKind
    public let platforms: [ApplePlatform]
    public init(source: SourceKind, platforms: [ApplePlatform]) { (self.source, self.platforms) = (source, platforms) }
    public func host(_ instance: StoryInstance) -> AnyView {
        AnyView(StoryMessageView(symbol: "nosign", title: "Unsupported on this host",
            detail: "\(source.displayName) stories run on \(platforms.map(\.rawValue).joined(separator: ", ")). Open this story in that catalog."))
    }
}

/// Lives in UILensCore because it also crosses the desktop–host protocol.
public typealias StoryEnvironment = UILensCore.StoryEnvironment

/// Handed to a story body: declares args and actions and exposes the story environment.
@MainActor
public final class StoryScope {
    public let id: StoryId
    public let environment: StoryEnvironment
    let args: ArgsState
    let log: ActionLog?
    private(set) var declared: [String] = []
    var problems: [String] = []
    let instrumentation = StoryInstrumentation()

    init(id: StoryId, args: ArgsState, log: ActionLog?, environment: StoryEnvironment) {
        (self.id, self.args, self.log, self.environment) = (id, args, log, environment)
    }

    // MARK: Args

    public func arg(_ name: String, _ value: String) -> Arg<String> { declare(name, value, control: nil) }
    public func arg(_ name: String, _ value: Bool) -> Arg<Bool> { declare(name, value, control: nil) }
    public func arg(_ name: String, _ value: RGBAColor) -> Arg<RGBAColor> { declare(name, value, control: nil) }
    public func arg<E: ArgEnum>(_ name: String, _ value: E) -> Arg<E> { declare(name, value, control: nil) }

    public func arg(_ name: String, _ value: Int, range: ClosedRange<Int>? = nil, step: Int = 1) -> Arg<Int> {
        declare(name, value, control: range.map { rangeControl(Double($0.lowerBound), Double($0.upperBound), Double(step)) })
    }

    public func arg(_ name: String, _ value: Double, range: ClosedRange<Double>? = nil, step: Double? = nil) -> Arg<Double> {
        declare(name, value, control: range.map { rangeControl($0.lowerBound, $0.upperBound, step ?? ($0.upperBound - $0.lowerBound) / 100) })
    }

    public func arg(_ name: String, _ value: AlignmentValue, axis: AlignmentAxis = .both) -> Arg<AlignmentValue> {
        declare(name, value, type: .alignment(axis: axis), control: nil)
    }

    /// Listed with its value, never editable.
    public func readOnly<T: ArgValueConvertible>(_ name: String, _ value: T) -> Arg<T> {
        declare(name, value, control: .success(.readOnly))
    }

    /// A value of a type UILens has no control for; listed by type name, always its default.
    @discardableResult
    public func other<T>(_ name: String, _ value: T) -> T {
        let shown = String(describing: value)
        _ = declare(name, OpaqueValue(text: shown), type: .other(typeName: String(describing: T.self)), control: nil)
        return value
    }

    private func declare<T: ArgValueConvertible>(_ name: String, _ value: T, type: ArgType? = nil,
                                                 control: Result<Control, ModelError>?) -> Arg<T> {
        do {
            let spec = try ArgSpec(name: name, type: type ?? T.argType, control: control?.get())
            if declared.contains(name) { problems.append("declares the arg \"\(name)\" twice") }
            declared.append(name)
            return args.declare(spec, value)
        } catch {
            problems.append(error.message)
            return Arg(spec: try! ArgSpec(name: name.isEmpty ? "invalid" : name, type: .other(typeName: "invalid")), default: value)
        }
    }

    /// An arg that another process declared.
    func declare(_ spec: ArgSpec, _ value: RemoteValue) {
        declared.append(spec.name)
        _ = args.declare(spec, value)
    }

    private func rangeControl(_ lo: Double, _ hi: Double, _ step: Double) -> Result<Control, ModelError> {
        do { return .success(try Control.range(lo, hi, step: step)) } catch { return .failure(error) }
    }

    // MARK: Actions

    /// A callback that records each call in the actions panel.
    public func action(_ name: String) -> () -> Void {
        let (log, id) = (log, id)
        return { MainActor.assumeIsolated { log?.record(story: id, name: name, arguments: []) } }
    }

    public func action1<A>(_ name: String) -> (A) -> Void {
        let (log, id) = (log, id)
        return { a in
            let text = String(describing: a)
            MainActor.assumeIsolated { log?.record(story: id, name: name, arguments: [text]) }
        }
    }

    public func action2<A, B>(_ name: String) -> (A, B) -> Void {
        let (log, id) = (log, id)
        return { a, b in
            let texts = [String(describing: a), String(describing: b)]
            MainActor.assumeIsolated { log?.record(story: id, name: name, arguments: texts) }
        }
    }
}

/// Holds the description of an `other` arg; never applied to a component.
struct OpaqueValue: ArgValueConvertible {
    let text: String
    static var argType: ArgType { .other(typeName: "opaque") }
    var argValue: ArgValue { .opaque(text) }
    init(text: String) { self.text = text }
    init?(argValue: ArgValue) { guard case .opaque(let t) = argValue else { return nil }; text = t }
}

public struct ActionEvent: Identifiable, Hashable, Sendable {
    public let id: Int
    public let story: StoryId
    public let name: String
    public let arguments: [String]
    public let time: Date
}

/// Bounded log of story callbacks, newest last.
@MainActor
@Observable
public final class ActionLog {
    public static let capacity = 500
    public private(set) var events: [ActionEvent] = []
    @ObservationIgnored private var next = 0
    /// Told each event as it is recorded; a preview host passes it on to the desktop.
    @ObservationIgnored public var onRecord: (ActionEvent) -> Void = { _ in }
    public init() {}

    public func record(story: StoryId, name: String, arguments: [String], time: Date = Date()) {
        next += 1
        let event = ActionEvent(id: next, story: story, name: name, arguments: arguments, time: time)
        events.append(event)
        onRecord(event)
        if events.count > ActionLog.capacity { events.removeFirst(events.count - ActionLog.capacity) }
    }

    public func clear() { events.removeAll() }
}

/// Time from an arg change to the next drawn frame, against a 100 ms budget (KMP `RenderTelemetry`).
@MainActor
@Observable
public final class RenderTelemetry {
    public static let budget: Duration = .milliseconds(100)
    public static let window = 50
    public private(set) var samples: [Duration] = []
    @ObservationIgnored private var pending: ContinuousClock.Instant?
    /// True where the stories run in another process: what is drawn here is not the story, so only
    /// the times that process reports count.
    @ObservationIgnored public var isRemote = false
    public init() {}

    public func argChanged() { if !isRemote { pending = .now } }

    /// Called by hosts once the change has been committed to the screen.
    public func frameDrawn() {
        guard let start = pending else { return }
        pending = nil
        record(start.duration(to: .now))
    }

    public func record(_ sample: Duration) {
        samples.append(sample)
        if samples.count > RenderTelemetry.window { samples.removeFirst() }
    }

    public var last: Duration? { samples.last }
    public var median: Duration? {
        guard !samples.isEmpty else { return nil }
        let sorted = samples.sorted()
        return sorted[sorted.count / 2]
    }
    public var overBudget: Bool { (median ?? .zero) > RenderTelemetry.budget }
}
