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
        for entry in index.stories {
            guard let info = facts[entry.id] else {
                issues.append("\(entry.id) is missing in apple-index.json")
                continue
            }
            var args: [(ArgSpec, RemoteValue)] = []
            for spec in entry.args {
                let value = info.defaults[spec.name]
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
