import Foundation

/// The type of value a story arg holds. Encoded as `{"type": "<name>", ...}` like KMP's sealed
/// `ArgType`, so either tool can read the other's index.
public enum ArgType: Hashable, Sendable {
    case text
    case boolean
    case integer
    case decimal
    /// One of `options`, in declaration order.
    case enumeration(options: [String])
    case color
    case alignment(axis: AlignmentAxis)
    /// A type with no control: listed with its name and never editable.
    case other(typeName: String)

    public static func enumeration(_ options: [String]) throws(ModelError) -> ArgType {
        guard !options.isEmpty else { throw ModelError("An enum arg needs at least one option") }
        guard Set(options).count == options.count else { throw ModelError("Enum options repeat: \(options)") }
        return .enumeration(options: options)
    }

    var isNumber: Bool { self == .integer || self == .decimal }

    public var displayName: String {
        switch self {
        case .text: "text"
        case .boolean: "boolean"
        case .integer: "integer"
        case .decimal: "decimal"
        case .enumeration: "enum"
        case .color: "color"
        case .alignment: "alignment"
        case .other(let name): name
        }
    }
}

public enum AlignmentAxis: String, Codable, Hashable, Sendable {
    case horizontal, vertical, both
}

extension ArgType: Codable {
    private enum CodingKeys: String, CodingKey { case type, options, axis, typeName }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "text": self = .text
        case "boolean": self = .boolean
        case "integer": self = .integer
        case "decimal": self = .decimal
        case "enum":
            do { self = try .enumeration(c.decode([String].self, forKey: .options)) } catch let error as ModelError {
                throw DecodingError.dataCorruptedError(forKey: .options, in: c, debugDescription: error.message)
            }
        case "color": self = .color
        case "alignment": self = .alignment(axis: try c.decode(AlignmentAxis.self, forKey: .axis))
        case "other": self = .other(typeName: try c.decode(String.self, forKey: .typeName))
        case let unknown: throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "Unknown arg type \"\(unknown)\"")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .text: try c.encode("text", forKey: .type)
        case .boolean: try c.encode("boolean", forKey: .type)
        case .integer: try c.encode("integer", forKey: .type)
        case .decimal: try c.encode("decimal", forKey: .type)
        case .enumeration(let options):
            try c.encode("enum", forKey: .type)
            try c.encode(options, forKey: .options)
        case .color: try c.encode("color", forKey: .type)
        case .alignment(let axis):
            try c.encode("alignment", forKey: .type)
            try c.encode(axis, forKey: .axis)
        case .other(let name):
            try c.encode("other", forKey: .type)
            try c.encode(name, forKey: .typeName)
        }
    }
}

/// The editor the controls panel shows for an arg.
public enum Control: Hashable, Sendable {
    case text
    case `switch`
    case select
    case number
    /// A slider from `min` to `max` in multiples of `step`.
    case range(min: Double, max: Double, step: Double)
    case color
    case alignment
    case readOnly

    public static func range(_ min: Double, _ max: Double, step: Double) throws(ModelError) -> Control {
        guard min.isFinite, max.isFinite, step.isFinite else { throw ModelError("Range bounds and step must be finite") }
        guard min < max else { throw ModelError("A range needs min < max, got \(min)..\(max)") }
        guard step > 0, step <= max - min else { throw ModelError("A range step must fit in \(min)..\(max), got \(step)") }
        return .range(min: min, max: max, step: step)
    }

    public func accepts(_ type: ArgType) -> Bool {
        switch self {
        case .text: type == .text
        case .switch: type == .boolean
        case .select: if case .enumeration = type { true } else { false }
        case .number, .range: type.isNumber
        case .color: type == .color
        case .alignment: if case .alignment = type { true } else { false }
        case .readOnly: true
        }
    }

    public static func defaultFor(_ type: ArgType) -> Control {
        switch type {
        case .text: .text
        case .boolean: .switch
        case .integer, .decimal: .number
        case .enumeration: .select
        case .color: .color
        case .alignment: .alignment
        case .other: .readOnly
        }
    }
}

extension Control: Codable {
    private enum CodingKeys: String, CodingKey { case type, min, max, step }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "text": self = .text
        case "boolean": self = .switch
        case "enum": self = .select
        case "number": self = .number
        case "range":
            do {
                self = try .range(c.decode(Double.self, forKey: .min), c.decode(Double.self, forKey: .max), step: c.decode(Double.self, forKey: .step))
            } catch let error as ModelError {
                throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: error.message)
            }
        case "color": self = .color
        case "alignment": self = .alignment
        case "readonly": self = .readOnly
        case let unknown: throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "Unknown control \"\(unknown)\"")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .text: try c.encode("text", forKey: .type)
        case .switch: try c.encode("boolean", forKey: .type)
        case .select: try c.encode("enum", forKey: .type)
        case .number: try c.encode("number", forKey: .type)
        case .range(let min, let max, let step):
            try c.encode("range", forKey: .type)
            try c.encode(min, forKey: .min)
            try c.encode(max, forKey: .max)
            try c.encode(step, forKey: .step)
        case .color: try c.encode("color", forKey: .type)
        case .alignment: try c.encode("alignment", forKey: .type)
        case .readOnly: try c.encode("readonly", forKey: .type)
        }
    }
}

/// One arg of a story: its name in the story's code, its type and the control that edits it.
public struct ArgSpec: Hashable, Sendable, Codable {
    public let name: String
    public let type: ArgType
    public let control: Control

    public init(name: String, type: ArgType, control: Control? = nil) throws(ModelError) {
        let control = control ?? Control.defaultFor(type)
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { throw ModelError("An arg name must not be blank") }
        guard control.accepts(type) else { throw ModelError("Arg \"\(name)\": control \(control) cannot edit a value of type \(type)") }
        (self.name, self.type, self.control) = (name, type, control)
    }

    private enum CodingKeys: String, CodingKey { case name, type, control }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        do {
            try self.init(name: c.decode(String.self, forKey: .name), type: c.decode(ArgType.self, forKey: .type),
                          control: c.decodeIfPresent(Control.self, forKey: .control))
        } catch let error as ModelError {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: error.message))
        }
    }

    public var isEditable: Bool { control != .readOnly }
}
