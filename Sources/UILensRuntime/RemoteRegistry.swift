import Foundation
import SwiftUI
import UILensCore

extension StoryRegistry {
    /// More stories than any catalog has; a host that sends more is broken.
    static let maxRemoteStories = 10_000

    /// The stories of another process, from the bytes of its `index.json` and `apple-index.json`.
    ///
    /// Each one is a proxy: it has the real id, args and controls, and `host` draws whatever stands
    /// for it here. The bytes come from project code, so anything that does not add up is refused
    /// or reported as an issue, and nothing in them reaches a component.
    public convenience init(index: Data, appleIndex: Data, issues: [String] = [], platforms: [ApplePlatform],
                            host: @escaping @MainActor (StoryInstance) -> AnyView) throws {
        let index = try StoryIndex.decode(index)
        guard index.stories.count <= Self.maxRemoteStories else {
            throw ModelError("The catalog lists \(index.stories.count) stories; at most \(Self.maxRemoteStories) are shown")
        }
        let apple = try JSONDecoder().decode(AppleIndex.self, from: appleIndex)
        guard apple.schemaVersion == AppleIndex.schemaVersion else {
            throw ModelError("apple-index.json has schema version \(apple.schemaVersion); this build reads version \(AppleIndex.schemaVersion) only")
        }
        let facts = Dictionary(apple.stories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var stories: [RegisteredStory] = []
        var issues = issues.prefix(100).map { String($0.prefix(1000)) }
        let known = Set(index.stories.map(\.id))
        let strangers = apple.stories.count { !known.contains($0.id) }, repeats = apple.stories.count - facts.count
        if strangers > 0 { issues.append("apple-index.json describes \(strangers) stories that index.json does not list") }
        if repeats > 0 { issues.append("apple-index.json describes \(repeats) stories more than once; the first description is used") }
        for entry in index.stories {
            guard let info = facts[entry.id] else {
                issues.append("\(entry.id) is missing in apple-index.json")
                continue
            }
            if let problem = Self.absurdity(of: entry, info) {
                issues.append("\(entry.id.value.prefix(200)) is left out: \(problem)")
                continue
            }
            var args: [(ArgSpec, RemoteValue)] = []
            for declared in entry.args {
                let spec = try Self.usable(declared), value = info.defaults[declared.name].map(Self.clamped)
                if spec != declared { issues.append("\(entry.id): the range of \"\(spec.name)\" is too wide for a slider; it is a number field here") }
                do {
                    guard let value else { throw ArgRejected(arg: spec.name, reason: "has no default in apple-index.json") }
                    // A value nobody can edit has no control that could check it.
                    args.append((spec, RemoteValue(argValue: spec.isEditable ? try spec.validate(value) : value)))
                } catch {
                    // Still listed, but not offered for editing: its control could not show the value.
                    issues.append("\(entry.id): \(error)")
                    args.append((try ArgSpec(name: spec.name, type: spec.type, control: .readOnly), RemoteValue(argValue: value ?? .opaque("unknown"))))
                }
            }
            let content = RemoteContent(source: info.source, platforms: info.platforms, resource: info.resource, view: host)
            let story = Story(entry.name, state: entry.state.name, tags: entry.tags, label: info.label, viewport: entry.viewport) { [args] scope in
                for (spec, value) in args { scope.declare(spec, value) }
                return content
            }
            stories.append(RegisteredStory(entry: entry, apple: info, story: story, problems: []))
        }
        self.init(stories: stories, issues: issues, platforms: platforms)
    }

    /// Decoding has already refused repeated ids and arg names. This refuses sizes that parse but
    /// would freeze or overflow the views that show them.
    private static func absurdity(of entry: StoryEntry, _ info: AppleStoryInfo) -> String? {
        if entry.title.segments.count > 32 { return "its title has \(entry.title.segments.count) levels" }
        if entry.args.count > 500 { return "it has \(entry.args.count) args" }
        if entry.tags.count > 100 { return "it has \(entry.tags.count) tags" }
        let options = entry.args.flatMap { spec -> [String] in if case .enumeration(let options) = spec.type { options } else { [] } }
        if options.count > 5000 { return "its args offer \(options.count) options" }
        let names: [String] = entry.title.segments + [entry.name, info.label ?? "", info.resource ?? ""] + entry.tags + entry.args.map(\.name) + options
        if let long = names.first(where: { $0.utf8.count > 1000 }) { return "a name of \(long.utf8.count) bytes" }
        for case .text(let text) in info.defaults.values where text.utf8.count > 100_000 { return "a default text of \(text.utf8.count) bytes" }
        return nil
    }

    /// A slider converts its position to `Int` and counts its steps; both must stay in reach.
    private static func usable(_ spec: ArgSpec) throws(ModelError) -> ArgSpec {
        guard case .range(let lo, let hi, let step) = spec.control, max(abs(lo), abs(hi)) > 1e15 || (hi - lo) / step > 1e6 else { return spec }
        return try ArgSpec(name: spec.name, type: spec.type, control: .number)
    }

    /// Decoding a color does not clamp its channels, and showing one converts them to bytes.
    private static func clamped(_ value: ArgValue) -> ArgValue {
        guard case .color(let c) = value else { return value }
        return .color(RGBAColor(red: c.red, green: c.green, blue: c.blue, alpha: c.alpha))
    }
}

/// Holds any arg value: the Swift type behind it exists only in the host, and `ArgSpec` has already
/// said whether a value fits.
struct RemoteValue: ArgValueConvertible {
    static let argType = ArgType.other(typeName: "remote")
    let argValue: ArgValue
}

extension RemoteValue {
    // Failable for the protocol; in an extension so that the memberwise initializer stays.
    init?(argValue: ArgValue?) { guard let argValue else { return nil }; self.argValue = argValue }
}

private struct RemoteContent: StoryContent {
    let source: SourceKind
    let platforms: [ApplePlatform]
    let resource: String?
    let view: @MainActor (StoryInstance) -> AnyView
    func host(_ instance: StoryInstance) -> AnyView { view(instance) }
}
