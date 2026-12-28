import Foundation
import Observation
import UILensCore

/// A story the registry accepted, with its index entries and its declaration.
public struct RegisteredStory: Identifiable {
    public let entry: StoryEntry
    public let apple: AppleStoryInfo
    public let story: Story
    /// Problems found during the dry run; the story is listed and shows them instead of a render.
    public let problems: [String]
    public var id: StoryId { entry.id }
    public var displayName: String { apple.label ?? entry.name }
}

/// The explicit, deterministic list of a project's stories (KMP `StoryRegistry`). Bad stories
/// are reported and skipped, never fatal.
@MainActor
public final class StoryRegistry {
    public let stories: [RegisteredStory]
    public let issues: [String]
    /// Where these stories run: this process, or the preview host they came from.
    public let platforms: [ApplePlatform]
    private let byId: [StoryId: Int]

    /// Takes stories whose ids are known to be unique.
    init(stories: [RegisteredStory], issues: [String], platforms: [ApplePlatform]) {
        (self.stories, self.issues, self.platforms) = (stories, issues, platforms)
        byId = Dictionary(uniqueKeysWithValues: stories.enumerated().map { ($1.id, $0) })
    }

    public init(_ types: [any UILensStoriesType.Type]) {
        var stories: [RegisteredStory] = [], issues: [String] = [], byId: [StoryId: Int] = [:]
        for type in types {
            let meta: StoriesMeta
            do { meta = try StoriesMeta(title: type.title, tags: type.tags) } catch {
                issues.append("\(type): \(error.message)")
                continue
            }
            for story in type.stories {
                do {
                    let registered = try StoryRegistry.dryRun(story, meta: meta)
                    if byId[registered.id] != nil {
                        issues.append("Story id \"\(registered.id)\" repeats; the second one (\(type)) is skipped")
                        continue
                    }
                    byId[registered.id] = stories.count
                    stories.append(registered)
                } catch {
                    issues.append("\(meta.title) / \(story.name): \(error)")
                }
            }
        }
        (self.stories, self.issues, self.byId, self.platforms) = (stories, issues, byId, ApplePlatform.current)
    }

    public func story(_ id: StoryId) -> RegisteredStory? { byId[id].map { stories[$0] } }

    public func index() throws -> StoryIndex { try StoryIndex(stories: stories.map(\.entry)) }
    public func appleIndex(discovered: [DiscoveredObject] = []) -> AppleIndex { AppleIndex(stories: stories.map(\.apple), discovered: discovered) }

    /// Runs the body once to collect its arg declarations. Bodies only capture closures, so no
    /// view or controller is created here.
    static func dryRun(_ story: Story, meta: StoriesMeta) throws -> RegisteredStory {
        let state = try StoryState.custom(story.state)
        let probe = try StoryEntry(meta: meta, name: story.name, tags: story.tags, state: state, viewport: story.viewport)
        let args = ArgsState()
        let scope = StoryScope(id: probe.id, args: args, log: nil, environment: StoryEnvironment())
        var problems: [String] = []
        var source = SourceKind.swiftui, platforms = ApplePlatform.current, resource: String?
        do {
            let content = try story.body(scope)
            (source, platforms, resource) = (content.source, content.platforms, content.resource)
        } catch {
            problems.append("The story body failed: \(error)")
        }
        problems += scope.problems
        let specs = args.all.map(\.spec)
        let entry = try StoryEntry(meta: meta, name: story.name, tags: story.tags, state: state, args: specs, viewport: story.viewport)
        let defaults = Dictionary(uniqueKeysWithValues: args.all.map { ($0.spec.name, $0.defaultValue) })
        let apple = AppleStoryInfo(id: entry.id, label: story.label, source: source, platforms: platforms, defaults: defaults, resource: resource,
                                   interactions: scope.instrumentation.interactions.map(\.name))
        return RegisteredStory(entry: entry, apple: apple, story: story, problems: problems)
    }
}

extension ApplePlatform {
    /// Platforms this build of the host can mount native code for.
    public static var current: [ApplePlatform] {
        #if os(macOS)
        [.macOS]
        #else
        [.iOS, .iPadOS]
        #endif
    }
}

/// One live instance of a story: its args survive story switches and body re-runs, as KMP's
/// `StoryHostState` keeps one `StoryInstance` per story.
@MainActor
@Observable
public final class StoryInstance {
    public let registered: RegisteredStory
    public let args = ArgsState()
    public let log: ActionLog
    public let telemetry: RenderTelemetry
    public private(set) var content: (any StoryContent)?
    public private(set) var failure: String?
    /// What the latest run of the body declared for the profiler.
    @ObservationIgnored public private(set) var instrumentation = StoryInstrumentation()
    /// Changing it gives the hosted view a new identity: a fresh view or controller is created.
    public private(set) var generation = 0
    public var environment: StoryEnvironment {
        didSet { if environment != oldValue { build() } }
    }

    public init(_ registered: RegisteredStory, log: ActionLog, telemetry: RenderTelemetry, environment: StoryEnvironment = .init()) {
        (self.registered, self.log, self.telemetry, self.environment) = (registered, log, telemetry, environment)
        args.onChange = { [weak telemetry] _ in telemetry?.argChanged() }
        build()
    }

    public var id: StoryId { registered.id }

    /// Re-runs the body with the same args state: unchanged declarations keep their values.
    public func build() {
        let scope = StoryScope(id: id, args: args, log: log, environment: environment)
        do {
            let made = try registered.story.body(scope)
            args.retain(Set(scope.declared))
            instrumentation = scope.instrumentation
            if scope.problems.isEmpty {
                (content, failure) = (made, nil)
            } else {
                (content, failure) = (nil, scope.problems.joined(separator: "\n"))
            }
        } catch {
            (content, failure) = (nil, "The story body failed: \(error)")
        }
    }

    /// Throws away the live view or controller and makes a new one with the current args.
    public func remount() { generation += 1 }
}
