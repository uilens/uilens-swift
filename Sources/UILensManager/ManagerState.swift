import Foundation
import Observation
import SwiftUI
import UILensCore
import UILensRuntime

/// Where the manager keeps its snapshot (KMP `ManagerStore`).
public protocol ManagerStore: Sendable {
    func load() -> Data?
    func save(_ data: Data)
}

public struct NoStore: ManagerStore {
    public init() {}
    public func load() -> Data? { nil }
    public func save(_ data: Data) {}
}

/// A group of the catalog tree: title segments, child groups and the stories filed under it.
public struct CatalogNode: Identifiable, Hashable {
    public let path: [String]
    public var children: [CatalogNode] = []
    public var stories: [StoryId] = []
    public var id: String { path.joined(separator: "/") }
    public var name: String { path.last ?? "" }
    public var count: Int { stories.count + children.reduce(0) { $0 + $1.count } }
}

/// Filters and groups stories into the tree. Pure, so the sidebar's behavior is unit-tested.
public enum Catalog {
    public static func matches(_ story: RegisteredStory, search: String, tags: Set<String>, platforms: Set<ApplePlatform>) -> Bool {
        if !tags.isEmpty, !tags.isSubset(of: Set(story.entry.tags)) { return false }
        if !platforms.isEmpty, platforms.isDisjoint(with: Set(story.apple.platforms)) { return false }
        let words = search.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return true }
        let haystack = ([story.entry.name, story.displayName, story.id.value, story.apple.source.displayName]
            + story.entry.title.segments + story.entry.tags).joined(separator: " ").lowercased()
        return words.allSatisfy { haystack.contains($0) }
    }

    public static func tree(_ stories: [RegisteredStory], search: String = "", tags: Set<String> = [], platforms: Set<ApplePlatform> = []) -> [CatalogNode] {
        var root = CatalogNode(path: [])
        for story in stories where matches(story, search: search, tags: tags, platforms: platforms) {
            insert(story.id, at: story.entry.title.segments[...], into: &root)
        }
        return root.children
    }

    private static func insert(_ id: StoryId, at path: ArraySlice<String>, into node: inout CatalogNode) {
        guard let head = path.first else { node.stories.append(id); return }
        if let index = node.children.firstIndex(where: { $0.name == head }) {
            insert(id, at: path.dropFirst(), into: &node.children[index])
        } else {
            var child = CatalogNode(path: node.path + [head])
            insert(id, at: path.dropFirst(), into: &child)
            node.children.append(child)
        }
    }

    /// Story IDs in tree order, for keyboard next/previous.
    public static func flatten(_ nodes: [CatalogNode]) -> [StoryId] {
        nodes.flatMap { $0.stories + flatten($0.children) }
    }
}

/// One accepted arg edit, for undo and redo of preview controls.
public struct ArgEdit: Hashable, Sendable {
    public let story: StoryId
    public let name: String
    public let old: ArgValue
    public let new: ArgValue
}

public enum SideTab: String, CaseIterable, Sendable { case controls, tests, profiling }

/// Everything the manager shows, observable by its views (KMP `ManagerState`).
@MainActor
@Observable
public final class ManagerState {
    public private(set) var registry: StoryRegistry
    public let log = ActionLog()
    public let telemetry = RenderTelemetry()
    @ObservationIgnored let store: ManagerStore

    /// The catalog's name, shown above the story tree.
    public var title = "UILens Swift"
    /// Set when `uilens watch` relaunched this process; cleared once the story's first frame is up.
    public var reloadStartedAt: Date?
    /// Change-to-preview time of the relaunch that started this process.
    public private(set) var reloadMillis: Int?
    public var timingsFile: URL?
    public var reloadController: ReloadController?
    /// The Tests panel's link to `uilens watch`; nil when the host has no state directory.
    public var tests: TestsModel? {
        didSet {
            tests?.selected = tests?.selected ?? restoredTest
            tests?.onSelect = { [weak self] in self?.save() }
        }
    }
    @ObservationIgnored private var restoredTest: TestId?
    /// The Profiling panel's link to a connected preview host; nil where nothing can be profiled,
    /// such as a catalog that hosts its own stories.
    public var profiling: ProfilingModel?
    /// Shown between the toolbar and the canvas where the stories run in another process.
    @ObservationIgnored public var previewBar: (@MainActor () -> AnyView)?
    /// The canvas in its window, with the origin at the top left.
    @ObservationIgnored public internal(set) var canvasFrame = CGRect.zero

    /// Called once the selected story has drawn after launch: closes the change-to-preview interval.
    public func firstFrameDrawn() {
        guard let started = reloadStartedAt else { return }
        reloadStartedAt = nil
        let millis = Int((Date().timeIntervalSince(started) * 1000).rounded())
        reloadMillis = millis
        if let timingsFile { ReloadTiming(kind: .changeToPreview, millis: millis, story: selected?.value).append(to: timingsFile) }
    }
    public var selected: StoryId? { didSet { if selected != oldValue { save() } } }
    public var search = "" { didSet { save() } }
    public var tags: Set<String> = [] { didSet { save() } }
    public var platforms: Set<ApplePlatform> = [] { didSet { save() } }
    public var collapsed: Set<[String]> = [] { didSet { save() } }
    public var canvas: [StoryId: CanvasSettings] = [:] { didSet { applyEnvironment(); save() } }
    public var sideTab: SideTab = .controls { didSet { save() } }
    public var environment = StoryEnvironment() {
        didSet { applyEnvironment(); save() }
    }
    public private(set) var notices: [String] = []
    public private(set) var rejected: [String: String] = [:]
    public private(set) var undoStack: [ArgEdit] = []
    public private(set) var redoStack: [ArgEdit] = []
    public var windowFrame: [Double]? { didSet { save() } }
    public var variants: [StoryId: [String: [String: ArgValue]]] = [:] { didSet { save() } }

    @ObservationIgnored private var instances: [StoryId: StoryInstance] = [:]
    @ObservationIgnored private var pendingArgs: [StoryId: [String: SavedArg]] = [:]
    @ObservationIgnored private var restoring = true

    public init(registry: StoryRegistry, store: ManagerStore = NoStore()) {
        self.registry = registry
        self.store = store
        notices = registry.issues
        let snapshot = ManagerSnapshot.restore(store.load()) { notices.append($0) }
        apply(snapshot)
        restoring = false
    }

    /// Shows another build of the same stories. What the person set stays: args, selection, undo and
    /// the environment; what no longer fits is dropped with a notice.
    public func replace(registry new: StoryRegistry) {
        pendingArgs = snapshot.args
        instances = [:]
        notices.removeAll { registry.issues.contains($0) }
        notices += new.issues
        registry = new
        rejected = [:]
        let known = { (edit: ArgEdit) in new.story(edit.story)?.entry.args.contains { $0.name == edit.name } == true }
        undoStack.removeAll { !known($0) }
        redoStack.removeAll { !known($0) }
        if let id = selected, new.story(id) == nil {
            notices.append("The story \(id) is no longer in the catalog")
            selected = nil
        }
        if selected == nil { selected = Catalog.flatten(tree).first }
        save()
    }

    public var allTags: [String] {
        var seen: [String] = []
        for tag in registry.stories.flatMap(\.entry.tags) where !seen.contains(tag) { seen.append(tag) }
        return seen
    }

    public var tree: [CatalogNode] { Catalog.tree(registry.stories, search: search, tags: tags, platforms: platforms) }

    public var current: StoryInstance? { selected.flatMap(instance(for:)) }

    /// One instance per story, created on first view and kept, so values survive switching.
    public func instance(for id: StoryId) -> StoryInstance? {
        // Asked first even for a known instance, so a view that shows it follows `replace(registry:)`.
        guard let story = registry.story(id) else { return nil }
        if let existing = instances[id] { return existing }
        let made = StoryInstance(story, log: log, telemetry: telemetry, environment: resolvedEnvironment(for: id))
        if let saved = pendingArgs.removeValue(forKey: id) {
            let report = SavedArg.restore(saved, against: made.args.all.map(\.spec))
            _ = made.args.load(report.kept)
            for (name, reason) in report.dropped.sorted(by: { $0.key < $1.key }) {
                notices.append("\(story.displayName): \(name) restarts from its default (\(reason))")
            }
        }
        made.args.onChange = { [weak self, weak telemetry] _ in
            telemetry?.argChanged()
            self?.save()
        }
        instances[id] = made
        return made
    }

    /// "System" appearance follows the canvas background, so a story never draws dark-mode text
    /// on a light canvas just because the catalog window itself is dark.
    public func resolvedEnvironment(for id: StoryId) -> StoryEnvironment {
        var env = environment
        guard env.appearance == .system else { return env }
        let s = settings(for: id)
        switch s.background {
        case .dark: env.appearance = .dark
        case .custom: env.appearance = s.customColor.luminance < 0.5 ? .dark : .light
        case .light, .checkerboard: env.appearance = .light
        }
        return env
    }

    private func applyEnvironment() {
        for (id, instance) in instances { instance.environment = resolvedEnvironment(for: id) }
    }

    public func settings(for id: StoryId) -> CanvasSettings { canvas[id] ?? CanvasSettings() }
    public func update(_ id: StoryId, _ change: (inout CanvasSettings) -> Void) {
        var value = settings(for: id)
        change(&value)
        canvas[id] = value
    }

    // MARK: Mode A edits

    /// Writes a value through validation; a rejected value keeps the old one and records why.
    public func set(_ name: String, _ value: ArgValue, recordUndo: Bool = true) {
        guard let instance = current, let arg = instance.args[name] else { return }
        let old = arg.current
        let key = "\(instance.id.value)#\(name)"
        do {
            try instance.args.set(name, value)
            rejected[key] = nil
            if recordUndo, old != arg.current {
                undoStack.append(ArgEdit(story: instance.id, name: name, old: old, new: arg.current))
                redoStack.removeAll()
            }
        } catch {
            rejected[key] = error.reason
        }
    }

    public func rejection(for name: String) -> String? {
        guard let id = selected else { return nil }
        return rejected["\(id.value)#\(name)"]
    }

    public func clearRejection(for name: String) {
        guard let id = selected else { return }
        rejected["\(id.value)#\(name)"] = nil
    }

    public func reset(_ name: String) {
        guard let instance = current, let arg = instance.args[name] else { return }
        set(name, arg.defaultValue)
        rejected["\(instance.id.value)#\(name)"] = nil
    }

    public func resetAll() {
        guard let instance = current else { return }
        for arg in instance.args.all where !arg.isDefault && arg.spec.isEditable { set(arg.spec.name, arg.defaultValue) }
        rejected = rejected.filter { !$0.key.hasPrefix("\(instance.id.value)#") }
    }

    public func undo() {
        guard let edit = undoStack.popLast() else { return }
        selected = edit.story
        set(edit.name, edit.old, recordUndo: false)
        redoStack.append(edit)
    }

    public func redo() {
        guard let edit = redoStack.popLast() else { return }
        selected = edit.story
        set(edit.name, edit.new, recordUndo: false)
        undoStack.append(edit)
    }

    // MARK: Variants

    public func saveVariant(named name: String) {
        guard let instance = current, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        variants[instance.id, default: [:]][name] = instance.args.overrides.mapValues(\.value)
    }

    public func applyVariant(named name: String) {
        guard let instance = current, let values = variants[instance.id]?[name] else { return }
        instance.args.resetAll()
        let rejected = instance.args.load(values)
        for (arg, reason) in rejected { notices.append("Variant \"\(name)\": \(arg) was not applied (\(reason))") }
    }

    public func deleteVariant(named name: String) {
        guard let id = selected else { return }
        variants[id]?[name] = nil
    }

    public func dismissNotices() { notices.removeAll() }

    public func note(_ message: String) { notices.append(message) }

    public func select(offset: Int) {
        let order = Catalog.flatten(tree)
        guard !order.isEmpty else { return }
        guard let current = selected, let index = order.firstIndex(of: current) else { selected = order.first; return }
        selected = order[min(max(index + offset, 0), order.count - 1)]
    }

    // MARK: Snapshot

    public var snapshot: ManagerSnapshot {
        var s = ManagerSnapshot()
        s.selected = selected
        s.collapsed = collapsed.sorted { $0.joined(separator: "/") < $1.joined(separator: "/") }
        s.tags = tags.sorted()
        s.canvas = canvas
        s.search = search
        s.platforms = platforms.sorted()
        s.sideTab = sideTab.rawValue
        s.appearance = environment.appearance.rawValue
        s.windowFrame = windowFrame
        s.variants = variants
        s.selectedTest = tests?.selected ?? restoredTest
        var args = pendingArgs
        for (id, instance) in instances {
            let overrides = instance.args.overrides
            args[id] = overrides.isEmpty ? nil : overrides
        }
        s.args = args
        return s
    }

    private func apply(_ s: ManagerSnapshot) {
        // A story removed by a reload is dropped from the selection with a notice.
        if let id = s.selected, registry.story(id) == nil {
            notices.append("The story \(id) is no longer in the catalog")
        } else {
            selected = s.selected
        }
        collapsed = Set(s.collapsed)
        tags = Set(s.tags).intersection(allTags)
        canvas = s.canvas
        search = s.search
        platforms = Set(s.platforms)
        sideTab = SideTab(rawValue: s.sideTab) ?? .controls
        environment.appearance = StoryEnvironment.Appearance(rawValue: s.appearance) ?? .system
        windowFrame = s.windowFrame
        variants = s.variants
        restoredTest = s.selectedTest
        pendingArgs = s.args
        if selected == nil { selected = Catalog.flatten(tree).first }
    }

    public func save() {
        guard !restoring, let data = try? snapshot.encoded() else { return }
        store.save(data)
    }
}
