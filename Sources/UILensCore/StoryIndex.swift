import Foundation

/// What a stories type says about all its stories: the catalog title and shared tags.
public struct StoriesMeta: Hashable, Sendable, Codable {
    public let title: TitlePath
    public let tags: [String]

    public init(title: TitlePath, tags: [String] = []) throws(ModelError) {
        try requireTags(tags)
        (self.title, self.tags) = (title, tags)
    }

    public init(title: String, tags: [String] = []) throws(ModelError) {
        try self.init(title: TitlePath.parse(title), tags: tags)
    }
}

/// One story in the index. Field names and invariants match KMP `StoryEntry`.
public struct StoryEntry: Hashable, Sendable {
    public let title: TitlePath
    public let name: String
    public let tags: [String]
    public let state: StoryState
    public let args: [ArgSpec]
    public let id: StoryId
    public let viewport: Viewport?

    public init(title: TitlePath, name: String, tags: [String] = [], state: StoryState = .default,
                args: [ArgSpec] = [], viewport: Viewport? = nil) throws(ModelError) {
        try requireTags(tags)
        let id = try StoryId.of(title, name)
        let names = args.map(\.name)
        guard Set(names).count == names.count else { throw ModelError("Story \"\(id)\" declares an arg twice: \(names)") }
        (self.title, self.name, self.tags, self.state, self.args, self.id, self.viewport) = (title, name, tags, state, args, id, viewport)
    }

    public init(meta: StoriesMeta, name: String, tags: [String] = [], state: StoryState = .default,
                args: [ArgSpec] = [], viewport: Viewport? = nil) throws(ModelError) {
        var merged = meta.tags
        for tag in tags where !merged.contains(tag) { merged.append(tag) }
        try self.init(title: meta.title, name: name, tags: merged, state: state, args: args, viewport: viewport)
    }
}

extension StoryEntry: Codable {
    private enum CodingKeys: String, CodingKey { case title, name, tags, state, args, id, viewport }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        do {
            try self.init(
                title: c.decode(TitlePath.self, forKey: .title),
                name: c.decode(String.self, forKey: .name),
                tags: c.decodeIfPresent([String].self, forKey: .tags) ?? [],
                state: c.decodeIfPresent(StoryState.self, forKey: .state) ?? .default,
                args: c.decodeIfPresent([ArgSpec].self, forKey: .args) ?? [],
                viewport: c.decodeIfPresent(Viewport.self, forKey: .viewport))
        } catch let error as ModelError {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: error.message))
        }
        if let stored = try c.decodeIfPresent(StoryId.self, forKey: .id), stored != id {
            throw DecodingError.dataCorruptedError(forKey: .id, in: c,
                debugDescription: "Story id \"\(stored)\" does not match \"\(id)\", derived from its title and name")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(title, forKey: .title)
        try c.encode(name, forKey: .name)
        try c.encode(tags, forKey: .tags)
        try c.encode(state, forKey: .state)
        try c.encode(args, forKey: .args)
        try c.encode(id, forKey: .id)
        // KMP encodes defaults, so an absent viewport is written as an explicit null.
        try c.encode(viewport, forKey: .viewport)
    }
}

public struct UnsupportedSchemaVersion: Error, Equatable, CustomStringConvertible {
    public let found: Int?
    public var description: String {
        "Story index schema version \(found.map(String.init) ?? "is missing"); this build reads version \(StoryIndex.schemaVersion) only"
    }
}

/// Every story of a project. `index.json` stays readable by UILens KMP: KMP's decoder rejects
/// unknown keys, so Apple-only facts live in ``AppleIndex`` instead.
public struct StoryIndex: Hashable, Sendable {
    public static let schemaVersion = 1
    public let stories: [StoryEntry]

    public init(stories: [StoryEntry]) throws(ModelError) {
        var seen = Set<StoryId>(), repeated = Set<StoryId>()
        for story in stories where !seen.insert(story.id).inserted { repeated.insert(story.id) }
        guard repeated.isEmpty else { throw ModelError("Story ids repeat: \(repeated.map(\.value).sorted())") }
        self.stories = stories
    }

    public func encode() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        return try encoder.encode(Wire(stories: stories, schemaVersion: StoryIndex.schemaVersion))
    }

    /// The version is read on its own first, so another version's layout need not parse at all.
    public static func decode(_ data: Data) throws -> StoryIndex {
        let root = try JSONSerialization.jsonObject(with: data)
        guard let object = root as? [String: Any] else { throw ModelError("A story index is a JSON object") }
        let version = (object["schemaVersion"] as? NSNumber).flatMap { CFGetTypeID($0) == CFBooleanGetTypeID() ? nil : $0.intValue }
        guard version == schemaVersion else { throw UnsupportedSchemaVersion(found: version) }
        return try StoryIndex(stories: JSONDecoder().decode(Wire.self, from: data).stories)
    }

    private struct Wire: Codable {
        let stories: [StoryEntry]
        let schemaVersion: Int
    }
}

/// How a story's view is made, as recorded in ``AppleIndex``.
public enum SourceKind: String, Codable, Hashable, Sendable, CaseIterable {
    case swiftui
    case appkitCode = "appkit-code"
    case uikitCode = "uikit-code"
    case xib
    case storyboard

    public var displayName: String {
        switch self {
        case .swiftui: "SwiftUI"
        case .appkitCode: "AppKit"
        case .uikitCode: "UIKit"
        case .xib: "XIB"
        case .storyboard: "Storyboard"
        }
    }
}

public enum ApplePlatform: String, Codable, Hashable, Sendable, CaseIterable, Comparable {
    case macOS, iOS, iPadOS
    public static func < (a: Self, b: Self) -> Bool { allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)! }
}

/// Apple-only facts about a story, kept next to `index.json` in `apple-index.json`.
public struct AppleStoryInfo: Hashable, Sendable, Codable {
    public let id: StoryId
    /// Display-only name; changing it never changes the ID.
    public var label: String?
    public var source: SourceKind
    public var platforms: [ApplePlatform]
    public var defaults: [String: ArgValue]
    /// Resource the story loads, such as `Notice.xib` or `Main.storyboard#Form`.
    public var resource: String?
    /// Interactions the story declares for profiling. Nil when it declares none, and from an older host.
    public var interactions: [String]?

    public init(id: StoryId, label: String? = nil, source: SourceKind, platforms: [ApplePlatform],
                defaults: [String: ArgValue] = [:], resource: String? = nil, interactions: [String] = []) {
        (self.id, self.label, self.source, self.platforms, self.defaults, self.resource) = (id, label, source, platforms, defaults, resource)
        self.interactions = interactions.isEmpty ? nil : interactions
    }
}

public struct AppleIndex: Hashable, Sendable, Codable {
    public static let schemaVersion = 1
    public var schemaVersion: Int
    public var stories: [AppleStoryInfo]
    public var discovered: [DiscoveredObject]

    public init(stories: [AppleStoryInfo], discovered: [DiscoveredObject] = []) {
        (self.schemaVersion, self.stories, self.discovered) = (AppleIndex.schemaVersion, stories, discovered)
    }

    public func encode() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}

/// A top-level object found in a XIB or storyboard by the metadata scan.
public struct DiscoveredObject: Hashable, Sendable, Codable {
    public var file: String
    public var kind: SourceKind
    public var element: String
    public var customClass: String?
    public var identifier: String?
    public var outlets: [String]
    public var runtimeAttributes: [String: String]

    public init(file: String, kind: SourceKind, element: String, customClass: String? = nil, identifier: String? = nil,
                outlets: [String] = [], runtimeAttributes: [String: String] = [:]) {
        (self.file, self.kind, self.element, self.customClass, self.identifier, self.outlets, self.runtimeAttributes) =
            (file, kind, element, customClass, identifier, outlets, runtimeAttributes)
    }
}

func requireTags(_ tags: [String]) throws(ModelError) {
    guard !tags.contains(where: { $0.trimmingCharacters(in: .whitespaces).isEmpty }) else {
        throw ModelError("A tag must not be blank: \(tags)")
    }
}
