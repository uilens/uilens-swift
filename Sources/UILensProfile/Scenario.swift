import Foundation
import UILensCore
import UILensProtocol

extension ProfileScenario {
    /// For people, and exactly what `uilens profile --scenario` takes.
    public var summary: String {
        switch self {
        case .mount: "mount"
        case .argChange(let arg, let values): "arg-change:\(arg)=\(values.map(\.displayText).joined(separator: ","))"
        case .interaction(let name): "interaction:\(name)"
        case .observe(let millis): "observe:\(millis)"
        }
    }

    /// Reads ``summary``. The arg values are checked against the story's own declarations.
    public init(parsing text: String, args: [ArgSpec]) throws(ProfileFileError) {
        let parts = text.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let rest = parts.count > 1 ? parts[1] : ""
        switch parts[0] {
        case "mount" where parts.count == 1: self = .mount
        case "observe":
            guard let millis = Int(rest), millis > 0 else { throw ProfileFileError("observe needs milliseconds, such as observe:1000") }
            self = .observe(durationMillis: millis)
        case "interaction":
            guard !rest.trimmingCharacters(in: .whitespaces).isEmpty else { throw ProfileFileError("interaction needs a name the story declares, such as interaction:open") }
            self = .interaction(name: rest)
        case "arg-change":
            guard let equals = rest.firstIndex(of: "=") else { throw ProfileFileError("arg-change needs an arg and values, such as arg-change:title=Short,Long") }
            let name = String(rest[..<equals])
            let spec = try args.named(name)
            var values: [ArgValue] = []
            for part in rest[rest.index(after: equals)...].split(separator: ",", omittingEmptySubsequences: false) { values.append(try spec.parse(String(part))) }
            guard Set(values).count >= 2 else { throw ProfileFileError("arg-change:\(name) needs at least two different values, separated by commas") }
            self = .argChange(arg: name, values: values)
        default: throw ProfileFileError("\"\(text)\" is not a scenario: mount, arg-change:<arg>=<value>,<value>, interaction:<name> or observe:<ms>")
        }
    }
}

extension [ArgSpec] {
    public func named(_ name: String) throws(ProfileFileError) -> ArgSpec {
        guard let spec = first(where: { $0.name == name }) else {
            throw ProfileFileError("The story has no arg \"\(name)\"" + (isEmpty ? "" : "; it has \(map(\.name).joined(separator: ", "))"))
        }
        return spec
    }
}

extension ArgSpec {
    /// Reads a value as ``ArgValue/displayText`` writes it, then applies the arg's own validation.
    public func parse(_ text: String) throws(ProfileFileError) -> ArgValue {
        let word = text.trimmingCharacters(in: .whitespaces)
        let value: ArgValue? = switch type {
        case .text: .text(text)
        case .boolean: Bool(word).map(ArgValue.boolean)
        case .integer: Int(word).map(ArgValue.integer)
        case .decimal: Double(word).map(ArgValue.decimal)
        case .enumeration: .enumCase(word)
        case .color: RGBAColor(hex: word).map(ArgValue.color)
        case .alignment: Self.alignment(word)
        case .other: nil
        }
        guard let value else { throw ProfileFileError("Arg \"\(name)\": \"\(text)\" is not \(type.displayName)") }
        do { return try validate(value) } catch { throw ProfileFileError("\(error)") }
    }

    private static func alignment(_ word: String) -> ArgValue? {
        let parts = word.split(separator: "-").map(String.init)
        guard parts.count == 2, let v = VerticalPlacement(rawValue: parts[0]), let h = HorizontalPlacement(rawValue: parts[1]) else { return nil }
        return .alignment(AlignmentValue(horizontal: h, vertical: v))
    }
}
