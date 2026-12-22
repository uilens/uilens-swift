import Foundation

/// An sRGB color with alpha, each channel 0…1. Kept free of AppKit/UIKit so it can be saved,
/// validated and compared in the core.
public struct RGBAColor: Hashable, Sendable, Codable {
    public var red, green, blue, alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        func clamp(_ v: Double) -> Double { v.isFinite ? min(max(v, 0), 1) : 0 }
        (self.red, self.green, self.blue, self.alpha) = (clamp(red), clamp(green), clamp(blue), clamp(alpha))
    }

    /// Parses `RRGGBB` or `AARRGGBB` (KMP's custom background order), with or without `#`.
    public init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6 || text.count == 8, let raw = UInt32(text, radix: 16) else { return nil }
        let a = text.count == 8 ? Double((raw >> 24) & 0xFF) / 255 : 1
        self.init(red: Double((raw >> 16) & 0xFF) / 255, green: Double((raw >> 8) & 0xFF) / 255, blue: Double(raw & 0xFF) / 255, alpha: a)
    }

    public var hex: String {
        func byte(_ v: Double) -> Int { Int((v * 255).rounded()) }
        let rgb = String(format: "%02X%02X%02X", byte(red), byte(green), byte(blue))
        return alpha >= 1 ? "#\(rgb)" : String(format: "#%02X", byte(alpha)) + rgb
    }
}

public enum HorizontalPlacement: String, Codable, Hashable, Sendable, CaseIterable { case leading, center, trailing }
public enum VerticalPlacement: String, Codable, Hashable, Sendable, CaseIterable { case top, center, bottom }

/// A value for an alignment arg; the axis decides which halves are meaningful.
public struct AlignmentValue: Hashable, Sendable, Codable {
    public var horizontal: HorizontalPlacement
    public var vertical: VerticalPlacement
    public init(horizontal: HorizontalPlacement = .center, vertical: VerticalPlacement = .center) {
        (self.horizontal, self.vertical) = (horizontal, vertical)
    }
    public static let center = AlignmentValue()
}

/// A type-erased arg value as the controls panel, saved state and presets see it.
public enum ArgValue: Hashable, Sendable {
    case text(String)
    case boolean(Bool)
    case integer(Int)
    case decimal(Double)
    case enumCase(String)
    case color(RGBAColor)
    case alignment(AlignmentValue)
    /// The description of a value of an `other` type; shown, never applied.
    case opaque(String)

    public var displayText: String {
        switch self {
        case .text(let s): s
        case .boolean(let b): b ? "true" : "false"
        case .integer(let i): String(i)
        case .decimal(let d): String(d)
        case .enumCase(let s): s
        case .color(let c): c.hex
        case .alignment(let a): "\(a.vertical.rawValue)-\(a.horizontal.rawValue)"
        case .opaque(let s): s
        }
    }
}

extension ArgValue: Codable {
    private enum CodingKeys: String, CodingKey { case type, value }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "text": self = .text(try c.decode(String.self, forKey: .value))
        case "boolean": self = .boolean(try c.decode(Bool.self, forKey: .value))
        case "integer": self = .integer(try c.decode(Int.self, forKey: .value))
        case "decimal": self = .decimal(try c.decode(Double.self, forKey: .value))
        case "enum": self = .enumCase(try c.decode(String.self, forKey: .value))
        case "color": self = .color(try c.decode(RGBAColor.self, forKey: .value))
        case "alignment": self = .alignment(try c.decode(AlignmentValue.self, forKey: .value))
        case "other": self = .opaque(try c.decode(String.self, forKey: .value))
        case let unknown: throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "Unknown arg value type \"\(unknown)\"")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .text(let v): try c.encode("text", forKey: .type); try c.encode(v, forKey: .value)
        case .boolean(let v): try c.encode("boolean", forKey: .type); try c.encode(v, forKey: .value)
        case .integer(let v): try c.encode("integer", forKey: .type); try c.encode(v, forKey: .value)
        case .decimal(let v): try c.encode("decimal", forKey: .type); try c.encode(v, forKey: .value)
        case .enumCase(let v): try c.encode("enum", forKey: .type); try c.encode(v, forKey: .value)
        case .color(let v): try c.encode("color", forKey: .type); try c.encode(v, forKey: .value)
        case .alignment(let v): try c.encode("alignment", forKey: .type); try c.encode(v, forKey: .value)
        case .opaque(let v): try c.encode("other", forKey: .type); try c.encode(v, forKey: .value)
        }
    }
}

/// Why the controls panel refused a value; shown under the control while the old value stays.
public struct ArgRejected: Error, Equatable, Sendable, CustomStringConvertible {
    public let arg: String
    public let reason: String
    public init(arg: String, reason: String) { (self.arg, self.reason) = (arg, reason) }
    public var description: String { "Arg \"\(arg)\": \(reason)" }
}

extension ArgSpec {
    /// Checks that `value` fits this arg's type and control, as KMP `ArgsState.set` does.
    /// Integer input for a decimal arg is widened; nothing else is coerced.
    public func validate(_ value: ArgValue) throws(ArgRejected) -> ArgValue {
        func reject(_ reason: String) -> ArgRejected { ArgRejected(arg: name, reason: reason) }
        guard isEditable else { throw reject("the arg is read-only") }
        let checked: ArgValue
        switch (type, value) {
        case (.text, .text), (.boolean, .boolean), (.color, .color), (.alignment, .alignment):
            checked = value
        case (.integer, .integer):
            checked = value
        case (.decimal, .decimal(let d)):
            guard d.isFinite else { throw reject("\(d) is not a finite number") }
            checked = value
        case (.decimal, .integer(let i)):
            checked = .decimal(Double(i))
        case (.enumeration(let options), .enumCase(let option)):
            guard options.contains(option) else { throw reject("\"\(option)\" is not one of \(options.joined(separator: ", "))") }
            checked = value
        default:
            throw reject("a \(type.displayName) arg cannot take \(value.typeWord)")
        }
        if case .range(let lo, let hi, _) = control {
            let number: Double = switch checked {
            case .integer(let i): Double(i)
            case .decimal(let d): d
            default: lo
            }
            guard number >= lo, number <= hi else { throw reject("\(checked.displayText) is outside \(lo.clean)…\(hi.clean)") }
        }
        return checked
    }
}

extension ArgValue {
    var typeWord: String {
        switch self {
        case .text: "text"
        case .boolean: "a boolean"
        case .integer: "an integer"
        case .decimal: "a decimal"
        case .enumCase: "an enum case"
        case .color: "a color"
        case .alignment: "an alignment"
        case .opaque: "an opaque value"
        }
    }
}

extension Double {
    var clean: String { self == rounded() && abs(self) < 1e15 ? String(Int(self)) : String(self) }
}
