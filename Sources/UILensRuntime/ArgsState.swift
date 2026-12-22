import Foundation
import Observation
import UILensCore

/// A Swift type a story arg can hold, with its index type and its panel value.
public protocol ArgValueConvertible: Equatable {
    static var argType: ArgType { get }
    var argValue: ArgValue { get }
    init?(argValue: ArgValue)
}

extension String: ArgValueConvertible {
    public static var argType: ArgType { .text }
    public var argValue: ArgValue { .text(self) }
    public init?(argValue: ArgValue) { guard case .text(let v) = argValue else { return nil }; self = v }
}

extension Bool: ArgValueConvertible {
    public static var argType: ArgType { .boolean }
    public var argValue: ArgValue { .boolean(self) }
    public init?(argValue: ArgValue) { guard case .boolean(let v) = argValue else { return nil }; self = v }
}

extension Int: ArgValueConvertible {
    public static var argType: ArgType { .integer }
    public var argValue: ArgValue { .integer(self) }
    public init?(argValue: ArgValue) { guard case .integer(let v) = argValue else { return nil }; self = v }
}

extension Double: ArgValueConvertible {
    public static var argType: ArgType { .decimal }
    public var argValue: ArgValue { .decimal(self) }
    public init?(argValue: ArgValue) {
        switch argValue {
        case .decimal(let v): self = v
        case .integer(let v): self = Double(v)
        default: return nil
        }
    }
}

extension RGBAColor: ArgValueConvertible {
    public static var argType: ArgType { .color }
    public var argValue: ArgValue { .color(self) }
    public init?(argValue: ArgValue) { guard case .color(let v) = argValue else { return nil }; self = v }
}

extension AlignmentValue: ArgValueConvertible {
    public static var argType: ArgType { .alignment(axis: .both) }
    public var argValue: ArgValue { .alignment(self) }
    public init?(argValue: ArgValue) { guard case .alignment(let v) = argValue else { return nil }; self = v }
}

/// A Swift enum offered as a select. Options are the case names in declaration order, as KMP
/// uses enum entry names.
public protocol ArgEnum: ArgValueConvertible, CaseIterable {}

extension ArgEnum {
    public static var argType: ArgType { .enumeration(options: allCases.map { String(describing: $0) }) }
    public var argValue: ArgValue { .enumCase(String(describing: self)) }
    public init?(argValue: ArgValue) {
        guard case .enumCase(let name) = argValue, let match = Self.allCases.first(where: { String(describing: $0) == name }) else { return nil }
        self = match
    }
}

/// What the controls panel sees of an arg, whatever its Swift type.
@MainActor
public protocol AnyArg: AnyObject {
    var spec: ArgSpec { get }
    var current: ArgValue { get }
    var defaultValue: ArgValue { get }
    var isDefault: Bool { get }
    func apply(_ value: ArgValue) throws(ArgRejected)
    func reset()
}

/// One live arg. The story body reads ``value``; SwiftUI re-renders and native hosts re-run their
/// update closure when it changes.
@MainActor
@Observable
public final class Arg<T: ArgValueConvertible>: AnyArg {
    public let spec: ArgSpec
    public let `default`: T
    public private(set) var value: T

    init(spec: ArgSpec, default: T) {
        self.spec = spec
        self.default = `default`
        self.value = `default`
    }

    public var current: ArgValue { value.argValue }
    public var defaultValue: ArgValue { `default`.argValue }
    public var isDefault: Bool { value == `default` }

    public func apply(_ raw: ArgValue) throws(ArgRejected) {
        let checked = try spec.validate(raw)
        guard let typed = T(argValue: checked) else { throw ArgRejected(arg: spec.name, reason: "cannot hold \(checked.displayText)") }
        value = typed
    }

    public func reset() { value = `default` }
}

/// The args of one story instance, observable by the panel and the story.
@MainActor
@Observable
public final class ArgsState {
    public private(set) var all: [any AnyArg] = []
    /// Bumped on every accepted change, so native hosts know to re-apply args.
    public private(set) var version = 0
    @ObservationIgnored private var byName: [String: any AnyArg] = [:]
    /// Told the name of each changed arg, or nil when all were reset at once.
    @ObservationIgnored public var onChange: (String?) -> Void = { _ in }

    public init() {}

    public subscript(name: String) -> (any AnyArg)? { byName[name] }

    public func set(_ name: String, _ value: ArgValue) throws(ArgRejected) {
        guard let arg = byName[name] else { throw ArgRejected(arg: name, reason: "the story has no arg \"\(name)\"") }
        try arg.apply(value)
        version += 1
        onChange(name)
    }

    public func reset(_ name: String) {
        guard let arg = byName[name] else { return }
        arg.reset()
        version += 1
        onChange(name)
    }

    public func resetAll() {
        all.forEach { $0.reset() }
        version += 1
        onChange(nil)
    }

    /// Values that differ from their defaults, for saving and presets.
    public var overrides: [String: SavedArg] {
        var out: [String: SavedArg] = [:]
        for arg in all where !arg.isDefault { out[arg.spec.name] = SavedArg(spec: arg.spec, value: arg.current) }
        return out
    }

    /// Applies values without bumping per-arg notifications; used by restore and presets.
    public func load(_ values: [String: ArgValue]) -> [String: String] {
        var rejected: [String: String] = [:]
        for (name, value) in values {
            guard let arg = byName[name] else { rejected[name] = "the story has no arg \"\(name)\""; continue }
            do { try arg.apply(value) } catch { rejected[name] = error.reason }
        }
        version += 1
        onChange(nil)
        return rejected
    }

    func declare<T: ArgValueConvertible>(_ spec: ArgSpec, _ default: T) -> Arg<T> {
        if let existing = byName[spec.name] as? Arg<T>, existing.spec == spec, existing.default == `default` {
            return existing
        }
        // New, or its declaration changed under a running story: the old value may not fit the
        // new type, so the arg starts again from its default.
        let arg = Arg(spec: spec, default: `default`)
        if let old = byName[spec.name], let index = all.firstIndex(where: { $0 === old }) {
            all[index] = arg
        } else {
            all.append(arg)
        }
        byName[spec.name] = arg
        return arg
    }

    /// Drops args the latest run of the body no longer declares.
    func retain(_ names: Set<String>) {
        all.removeAll { !names.contains($0.spec.name) }
        byName = byName.filter { names.contains($0.key) }
    }
}
