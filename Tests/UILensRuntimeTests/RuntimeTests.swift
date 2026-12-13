import Foundation
import SwiftUI
import Testing
import UILensCore
@testable import UILensManager
@testable import UILensRuntime

enum Size: String, ArgEnum { case small, medium, large }

@MainActor
enum FixtureStories: UILensStoriesType {
    static let title = "Fixtures/Badge"
    static let tags = ["fixture"]
    static var bodyRuns = 0
    static var titleDefault = "Hello"

    static var stories: [Story] {
        Story("Default") { s in
            bodyRuns += 1
            let title = s.arg("title", titleDefault)
            let size = s.arg("size", Size.medium)
            let count = s.arg("count", 2, range: 0...10)
            let tap = s.action("onTap")
            s.other("model", URL(string: "https://example.invalid")!)
            return swiftUI { Button("\(title.value) \(size.value) \(count.value)", action: tap) }
        }
        Story("Loading", state: "loading", label: "Busy") { _ in swiftUI { ProgressView() } }
        Story("Broken") { _ in throw CocoaError(.fileNoSuchFile) }
        Story("Remote", state: "offline") { _ in UnsupportedContent(source: .uikitCode, platforms: [.iOS]) }
    }
}

@MainActor
enum DuplicateStories: UILensStoriesType {
    static let title = "Fixtures / Badge"
    static var stories: [Story] { Story("Default") { _ in swiftUI { EmptyView() } } }
}

@MainActor
enum BadTitleStories: UILensStoriesType {
    static let title = "///"
    static var stories: [Story] { Story("Default") { _ in swiftUI { EmptyView() } } }
}

final class MemoryStore: ManagerStore, @unchecked Sendable {
    var data: Data?
    func load() -> Data? { data }
    func save(_ data: Data) { self.data = data }
}

@MainActor
@Suite("Registry and dry run", .serialized)
struct RegistryTests {
    @Test func collectsTypedArgsWithoutMountingViews() throws {
        let registry = StoryRegistry([FixtureStories.self])
        let story = try #require(registry.story(StoryId("fixtures/badge--default")))
        #expect(story.entry.args.map(\.name) == ["title", "size", "count", "model"])
        #expect(story.entry.args[1].type == .enumeration(options: ["small", "medium", "large"]))
        #expect(story.entry.args[2].control == .range(min: 0, max: 10, step: 1))
        #expect(story.entry.args[3].type == .other(typeName: "URL"))
        #expect(story.apple.defaults["title"] == .text("Hello"))
        #expect(story.apple.source == .swiftui)
        #expect(story.entry.tags == ["fixture"])
    }

    @Test func reportsBadStoriesWithoutFailing() throws {
        let registry = StoryRegistry([FixtureStories.self, DuplicateStories.self, BadTitleStories.self])
        #expect(registry.stories.count == 4)
        #expect(registry.issues.contains { $0.contains("repeats") })
        #expect(registry.issues.contains { $0.contains("BadTitleStories") })
        let broken = try #require(registry.story(StoryId("fixtures/badge--broken")))
        #expect(broken.problems.first?.contains("body failed") == true)
        let remote = try #require(registry.story(StoryId("fixtures/badge--remote")))
        #expect(remote.apple.platforms == [.iOS])
        #expect(remote.entry.state.isCustom)
        #expect(try registry.story(StoryId("fixtures/badge--loading"))?.displayName == "Busy")
    }

    @Test func indexIsKMPReadableAndAppleFactsAreSeparate() throws {
        let registry = StoryRegistry([FixtureStories.self])
        let json = try JSONSerialization.jsonObject(with: registry.index().encode()) as! [String: Any]
        #expect(json["schemaVersion"] as? Int == 1)
        let first = (json["stories"] as! [[String: Any]])[0]
        #expect(Set(first.keys) == ["title", "name", "tags", "state", "args", "id", "viewport"])
        let apple = String(decoding: try registry.appleIndex().encode(), as: UTF8.self)
        #expect(apple.contains(#""source" : "swiftui""#))
    }
}

@MainActor
@Suite("Live args (Mode A)", .serialized)
struct ArgsStateTests {
    func instance() throws -> StoryInstance {
        let registry = StoryRegistry([FixtureStories.self])
        return StoryInstance(try #require(registry.story(StoryId("fixtures/badge--default"))), log: ActionLog(), telemetry: RenderTelemetry())
    }

    @Test func rejectedValuesKeepTheOldValue() throws {
        let i = try instance()
        try i.args.set("count", .integer(5))
        #expect(i.args["count"]?.current == .integer(5))
        #expect(throws: ArgRejected(arg: "count", reason: "42 is outside 0…10")) { try i.args.set("count", .integer(42)) }
        #expect(i.args["count"]?.current == .integer(5))
        #expect(throws: ArgRejected.self) { try i.args.set("model", .opaque("x")) }
        #expect(throws: ArgRejected.self) { try i.args.set("missing", .text("x")) }
    }

    @Test func valuesSurviveBodyReRuns() throws {
        let i = try instance()
        try i.args.set("title", .text("Changed"))
        let before = FixtureStories.bodyRuns
        i.build()
        #expect(FixtureStories.bodyRuns == before + 1)
        #expect(i.args["title"]?.current == .text("Changed"))
    }

    @Test func aChangedDeclarationRestartsFromItsDefault() throws {
        let i = try instance()
        try i.args.set("title", .text("Changed"))
        FixtureStories.titleDefault = "New default"
        defer { FixtureStories.titleDefault = "Hello" }
        i.build()
        #expect(i.args["title"]?.current == .text("New default"))
    }

    @Test func resetAndVersioning() throws {
        let i = try instance()
        let v = i.args.version
        try i.args.set("size", .enumCase("large"))
        i.args.reset("size")
        #expect(i.args["size"]?.isDefault == true)
        try i.args.set("title", .text("x"))
        i.args.resetAll()
        let allDefault = i.args.all.allSatisfy { $0.isDefault }
        #expect(allDefault)
        #expect(i.args.version == v + 4)
    }

    @Test func actionsAreLoggedAndBounded() throws {
        let log = ActionLog()
        let id = try StoryId("a--b")
        for n in 0..<(ActionLog.capacity + 10) { log.record(story: id, name: "tap", arguments: ["\(n)"]) }
        #expect(log.events.count == ActionLog.capacity)
        #expect(log.events.last?.arguments == ["\(ActionLog.capacity + 9)"])
        let scope = StoryScope(id: id, args: ArgsState(), log: log, environment: .init())
        scope.action1("select")(7)
        #expect(log.events.last?.name == "select")
        #expect(log.events.last?.arguments == ["7"])
    }

    @Test func telemetryMeasuresChangeToFrame() {
        let t = RenderTelemetry()
        t.frameDrawn()
        #expect(t.samples.isEmpty)
        t.argChanged()
        t.frameDrawn()
        #expect(t.samples.count == 1)
        #expect(!t.overBudget)
    }
}

@MainActor
@Suite("Manager state", .serialized)
struct ManagerStateTests {
    @Test func treeGroupsAndFilters() throws {
        let registry = StoryRegistry([FixtureStories.self])
        let tree = Catalog.tree(registry.stories)
        #expect(tree.map(\.name) == ["Fixtures"])
        #expect(tree[0].children[0].stories.count == 4)
        #expect(Catalog.flatten(Catalog.tree(registry.stories, search: "busy")).map(\.value) == ["fixtures/badge--loading"])
        #expect(Catalog.tree(registry.stories, tags: ["nope"]).isEmpty)
        // SwiftUI stories run everywhere; the broken story only knows the current host.
        #expect(Catalog.flatten(Catalog.tree(registry.stories, platforms: [.iOS])).map(\.value)
            == ["fixtures/badge--default", "fixtures/badge--loading", "fixtures/badge--remote"])
    }

    @Test func editsUndoAndPersistAcrossARelaunch() throws {
        let store = MemoryStore()
        let id = try StoryId("fixtures/badge--default")
        do {
            let state = ManagerState(registry: StoryRegistry([FixtureStories.self]), store: store)
            state.selected = id
            state.set("title", .text("Edited"))
            state.set("count", .integer(99))
            #expect(state.rejection(for: "count") == "99 is outside 0…10")
            state.set("count", .integer(3))
            #expect(state.rejection(for: "count") == nil)
            state.undo()
            #expect(state.current?.args["count"]?.current == .integer(2))
            state.redo()
            state.update(id) { $0.zoom = 200; $0.background = .dark }
            state.tags = ["fixture"]
            state.save()
        }
        let relaunched = ManagerState(registry: StoryRegistry([FixtureStories.self]), store: store)
        #expect(relaunched.selected == id)
        #expect(relaunched.tags == ["fixture"])
        #expect(relaunched.settings(for: id).zoom == 200)
        #expect(relaunched.current?.args["title"]?.current == .text("Edited"))
        #expect(relaunched.current?.args["count"]?.current == .integer(3))
    }

    @Test func restoreDropsIncompatibleOverridesWithANotice() throws {
        let store = MemoryStore()
        let id = try StoryId("fixtures/badge--default")
        var snapshot = ManagerSnapshot()
        snapshot.selected = id
        snapshot.args[id] = ["count": SavedArg(spec: try ArgSpec(name: "count", type: .text), value: .text("old type"))]
        store.data = try snapshot.encoded()
        let state = ManagerState(registry: StoryRegistry([FixtureStories.self]), store: store)
        #expect(state.current?.args["count"]?.current == .integer(2))
        #expect(state.notices.contains { $0.contains("count restarts from its default (its declaration changed)") })
    }

    @Test func removedSelectionFallsBackWithANotice() throws {
        let store = MemoryStore()
        var snapshot = ManagerSnapshot()
        snapshot.selected = try StoryId("fixtures/gone--default")
        store.data = try snapshot.encoded()
        let state = ManagerState(registry: StoryRegistry([FixtureStories.self]), store: store)
        #expect(state.notices.contains { $0.contains("no longer in the catalog") })
        #expect(state.selected?.value == "fixtures/badge--default")
    }

    @Test func variantsSaveAndApply() throws {
        let state = ManagerState(registry: StoryRegistry([FixtureStories.self]))
        state.selected = try StoryId("fixtures/badge--default")
        state.set("title", .text("Long title"))
        state.saveVariant(named: "Long")
        state.resetAll()
        state.applyVariant(named: "Long")
        #expect(state.current?.args["title"]?.current == .text("Long title"))
        #expect(Snippet.swift(story: state.current!, values: ["title": .text("Long title")]).contains(#"title: "Long title""#))
    }

    @Test func canvasScaleNeverDependsOnTheStory() throws {
        var s = CanvasSettings()
        let vp = try Viewport(width: 100, height: 100, density: 1)
        s.zoomMode = .pixels
        // One rendered pixel on one backing pixel: a 1x render on a 2x display shows at half size.
        #expect(CanvasView.scale(settings: s, viewport: vp, content: .zero, canvas: CGSize(width: 800, height: 600), backingScale: 2) == 0.5)
        #expect(CanvasView.scale(settings: s, viewport: vp, content: .zero, canvas: CGSize(width: 800, height: 600), backingScale: 1) == 1)
        #expect(CanvasView.scale(settings: s, viewport: nil, content: .zero, canvas: .zero, backingScale: 2) == 1)
        s.zoomMode = .fit
        #expect(CanvasView.scale(settings: s, viewport: vp, content: .zero, canvas: CGSize(width: 232, height: 532), backingScale: 2) == 2)
        s.zoomMode = .percent
        s.zoom = 150
        #expect(CanvasView.scale(settings: s, viewport: nil, content: CGSize(width: 10, height: 10), canvas: .zero, backingScale: 2) == 1.5)
    }
}

#if os(macOS)
@Suite struct InterfaceBuilderErrorTests {
    @Test func anUncompiledSourceFileSaysHowToFixTheBuild() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data().write(to: folder.appendingPathComponent("Notice.xib"))
        let bundle = try #require(Bundle(url: folder))
        let copied = HostError.missing("Notice", compiled: "nib", source: "xib", in: bundle).description
        #expect(copied.contains("Notice.xib was copied without being compiled"))
        let absent = HostError.missing("Other", compiled: "nib", source: "xib", in: bundle).description
        #expect(absent == "Missing resource: Other.nib in \(folder.lastPathComponent)")
    }
}
#endif
