import Foundation

/// Raised when a model value breaks one of its invariants. The message matches the reason the
/// KMP model gives, so both tools explain a bad index the same way.
public struct ModelError: Error, Equatable, CustomStringConvertible, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

/// Lower-case words joined by `-`. A word ends at anything that is not a letter or a digit, and
/// before a capital that follows a lower-case letter or a digit, so `PrimaryButton` and
/// `Primary button` both give `primary-button`. Same rule as KMP `slug`, so IDs match.
public func slug(_ text: String) throws(ModelError) -> String {
    var out = ""
    var previous: Character = " "
    for char in text {
        let startsWord = char.isUppercase && (previous.isLowercase || previous.isDecimalDigit)
        if !char.isLetterOrDigit || startsWord {
            if !out.isEmpty, out.last != "-" { out.append("-") }
        }
        if char.isLetterOrDigit { out.append(contentsOf: char.lowercased()) }
        previous = char
    }
    while out.last == "-" { out.removeLast() }
    guard !out.isEmpty else { throw ModelError("\"\(text)\" has no letter or digit to build an id from") }
    return out
}

extension Character {
    // Kotlin's isDigit is the Unicode Nd category; Swift's isNumber also admits fractions.
    var isDecimalDigit: Bool { unicodeScalars.count == 1 && unicodeScalars.first!.properties.numericType == .decimal }
    var isLetterOrDigit: Bool { isLetter || isDecimalDigit }
}

/// Where a component sits in the catalog: its groups, outermost first, then the component.
public struct TitlePath: Hashable, Sendable, CustomStringConvertible {
    public let segments: [String]

    public init(_ segments: [String]) throws(ModelError) {
        guard !segments.isEmpty else { throw ModelError("A title needs at least one segment") }
        for segment in segments { _ = try slug(segment) }
        guard segments.allSatisfy({ $0 == $0.trimmingCharacters(in: .whitespaces) && !$0.contains("/") }) else {
            throw ModelError("Title segments must be trimmed and must not contain '/': \(segments)")
        }
        self.segments = segments
    }

    /// Parses `Group/Subgroup/Component`. Spaces around a segment are dropped.
    public static func parse(_ title: String) throws(ModelError) -> TitlePath {
        try TitlePath(title.split(separator: "/", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) })
    }

    public var groups: [String] { Array(segments.dropLast()) }
    public var component: String { segments.last! }
    public var description: String { segments.joined(separator: "/") }
}

extension TitlePath: Codable {
    public init(from decoder: Decoder) throws {
        let segments = try decoder.singleValueContainer().decode([String].self)
        do { self = try TitlePath(segments) } catch {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: error.message))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(segments)
    }
}

/// Identifies a story in links, the index, saved state and golden file names. Derived from the
/// title path and the story name only (KMP rule), so a display label can change freely.
public struct StoryId: Hashable, Comparable, Sendable, CustomStringConvertible, Codable {
    public let value: String

    public init(_ value: String) throws(ModelError) {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ModelError("A story id must not be blank") }
        self.value = value
    }

    public static func of(_ title: TitlePath, _ storyName: String) throws(ModelError) -> StoryId {
        var parts: [String] = []
        for segment in title.segments { parts.append(try slug(segment)) }
        return try StoryId(parts.joined(separator: "/") + "--" + slug(storyName))
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        do { try self.init(raw) } catch {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: error.message))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }

    public var description: String { value }
    public static func < (lhs: StoryId, rhs: StoryId) -> Bool { lhs.value < rhs.value }
}

/// Which state of a component a story shows. The catalog marks the well-known ones.
public struct StoryState: Hashable, Sendable, CustomStringConvertible, Codable {
    public let name: String

    private init(unchecked name: String) { self.name = name }

    public static func custom(_ name: String) throws(ModelError) -> StoryState {
        guard (try? slug(name)) == name else { throw ModelError("A state name is lower-case words joined by '-': \"\(name)\"") }
        return StoryState(unchecked: name)
    }

    public static let `default` = StoryState(unchecked: "default")
    public static let loading = StoryState(unchecked: "loading")
    public static let empty = StoryState(unchecked: "empty")
    public static let error = StoryState(unchecked: "error")
    static let wellKnown: Set<StoryState> = [.default, .loading, .empty, .error]

    /// False for the four states UILens knows.
    public var isCustom: Bool { !StoryState.wellKnown.contains(self) }
    public var description: String { name }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        do { self = try StoryState.custom(raw) } catch {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: error.message))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(name)
    }
}

/// The size a screen story is laid out at, in points, and the density it is rendered at.
public struct Viewport: Hashable, Sendable, Codable, CustomStringConvertible {
    public static let maxSize = 8192
    public static let maxDensity: Double = 4

    public let width: Int
    public let height: Int
    public let density: Double

    public init(width: Int, height: Int, density: Double = 1) throws(ModelError) {
        guard (1...Viewport.maxSize).contains(width), (1...Viewport.maxSize).contains(height) else {
            throw ModelError("A viewport is 1 to \(Viewport.maxSize) dp on each side, not \(width)×\(height)")
        }
        guard density > 0, density <= Viewport.maxDensity else {
            throw ModelError("The density of a viewport is above 0 and at most \(Viewport.maxDensity), not \(density)")
        }
        (self.width, self.height, self.density) = (width, height, density)
    }

    private enum CodingKeys: String, CodingKey { case width, height, density }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        do {
            try self.init(width: c.decode(Int.self, forKey: .width), height: c.decode(Int.self, forKey: .height),
                          density: c.decodeIfPresent(Double.self, forKey: .density) ?? 1)
        } catch let error as ModelError {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: error.message))
        }
    }

    public var pixelWidth: Int { Int(Double(width) * density) }
    public var pixelHeight: Int { Int(Double(height) * density) }
    public var description: String {
        let d = density == density.rounded() ? String(Int(density)) : String(density)
        return "\(width)×\(height) @\(d)x"
    }
}
