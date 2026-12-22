import Foundation
import SwiftUI
import Testing
import UILensCore
@testable import UILensManager
@testable import UILensRuntime

/// A second build of the fixture: `size` lost its options, `count` is gone, a story was renamed.
@MainActor
private enum ChangedStories: UILensStoriesType {
    static let title = "Fixtures/Badge"
    static var stories: [Story] {
        Story("Default") { s in
            let title = s.arg("title", "Hello")
            _ = s.arg("size", 3)
            return swiftUI { Text(title.value) }
        }
    }
}

@MainActor
@Suite("Remote registry", .serialized)
struct RemoteRegistryTests {
    static let id = try! StoryId("fixtures/badge--default")

    func remote(_ types: [any UILensStoriesType.Type] = [FixtureStories.self]) throws -> StoryRegistry {
        let real = StoryRegistry(types)
        return try StoryRegistry(index: real.index().encode(), appleIndex: real.appleIndex().encode(), issues: real.issues, platforms: [.iOS]) { _ in AnyView(EmptyView()) }
    }

    @Test func proxiesHaveTheSameIndexArgsAndControls() throws {
        let real = StoryRegistry([FixtureStories.self]), proxy = try remote()
        #expect(try proxy.index() == real.index())
        #expect(proxy.appleIndex() == real.appleIndex())
        #expect(proxy.platforms == [.iOS])
        let instance = StoryInstance(try #require(proxy.story(Self.id)), log: ActionLog(), telemetry: RenderTelemetry())
        #expect(instance.failure == nil)
        #expect(instance.args.all.map(\.spec) == real.story(Self.id)?.entry.args)
        try instance.args.set("size", .enumCase("large"))
        #expect(throws: ArgRejected.self) { try instance.args.set("size", .enumCase("huge")) }
        #expect(throws: ArgRejected.self) { try instance.args.set("count", .integer(11)) }
        #expect(throws: ArgRejected.self) { try instance.args.set("title", .boolean(true)) }
        #expect(instance.args.overrides.mapValues(\.value) == ["size": .enumCase("large")])
        // A changed environment re-runs the proxy's body; the values must stay.
        instance.environment.rightToLeft = true
        #expect(instance.args["size"]?.current == .enumCase("large"))
    }

    @Test func malformedIndexesAreRefused() throws {
        let real = StoryRegistry([FixtureStories.self])
        let index = try real.index().encode(), apple = try real.appleIndex().encode()
        func make(_ index: Data, _ apple: Data) throws -> StoryRegistry { try StoryRegistry(index: index, appleIndex: apple, platforms: [.macOS]) { _ in AnyView(EmptyView()) } }
        #expect(throws: (any Error).self) { try make(Data("nope".utf8), apple) }
        #expect(throws: (any Error).self) { try make(Data("[]".utf8), apple) }
        #expect(throws: (any Error).self) { try make(index, Data("{}".utf8)) }
        #expect(throws: UnsupportedSchemaVersion.self) { try make(Data(#"{"stories":[],"schemaVersion":2}"#.utf8), apple) }
        #expect(throws: ModelError.self) { try make(index, Data(#"{"stories":[],"discovered":[],"schemaVersion":9}"#.utf8)) }
    }

    /// Everything here has once been a way to stop the reader: a trap, a recursion or a frozen view.
    @Test func hostileIndexesNeitherTrapNorHideTheGoodStories() throws {
        let good = #"{"title":["Kit","Good"],"name":"Fine","id":"kit/good--fine","args":[]}"#
        let goodFacts = #"{"id":"kit/good--fine","source":"swiftui","platforms":["macOS"],"defaults":{}}"#
        func load(_ stories: [String], _ facts: [String]) throws -> StoryRegistry {
            try StoryRegistry(index: Data(#"{"schemaVersion":1,"stories":[\#((stories + [good]).joined(separator: ","))]}"#.utf8),
                              appleIndex: Data(#"{"schemaVersion":1,"discovered":[],"stories":[\#((facts + [goodFacts]).joined(separator: ","))]}"#.utf8),
                              platforms: [.macOS]) { _ in AnyView(EmptyView()) }
        }
        func story(args: String, title: String = #"["Kit","Bad"]"#, id: String = "kit/bad--it") -> String { #"{"title":\#(title),"name":"It","id":"\#(id)","args":[\#(args)]}"# }
        func facts(_ defaults: String, id: String = "kit/bad--it") -> String { #"{"id":"\#(id)","source":"swiftui","platforms":["macOS"],"defaults":{\#(defaults)}}"# }

        #expect(throws: (any Error).self) { try load([good], []) }
        #expect(throws: (any Error).self) { try load([story(args: #"{"name":"a","type":{"type":"text"}},{"name":"a","type":{"type":"text"}}"#)], [facts("")]) }

        let twice = try load([], [goodFacts, facts("", id: "kit/nobody--here")])
        #expect(twice.stories.count == 1 && twice.issues.count == 2)

        let wide = try load([story(args: #"{"name":"n","type":{"type":"integer"},"control":{"type":"range","min":-1e300,"max":1e300,"step":1}}"#)], [facts(#""n":{"type":"integer","value":3}"#)])
        let instance = StoryInstance(try #require(wide.story(StoryId("kit/bad--it"))), log: ActionLog(), telemetry: RenderTelemetry())
        #expect(instance.args["n"]?.spec.control == .number)
        #expect(instance.args["n"]?.current == .integer(3))
        #expect(wide.issues.count == 1)

        let colour = try load([story(args: #"{"name":"c","type":{"type":"color"}}"#)], [facts(#""c":{"type":"color","value":{"red":1e300,"green":-5,"blue":0,"alpha":1}}"#)])
        let painted = StoryInstance(colour.stories[0], log: ActionLog(), telemetry: RenderTelemetry())
        #expect(painted.args["c"]?.current.displayText == "#FF0000")

        let deep = "[" + Array(repeating: #""a""#, count: 20_000).joined(separator: ",") + "]"
        let deepId = Array(repeating: "a", count: 20_000).joined(separator: "-")
        for bad in [story(args: (0..<501).map { #"{"name":"a\#($0)","type":{"type":"text"}}"# }.joined(separator: ",")),
                    story(args: #"{"name":"\#(String(repeating: "x", count: 5000))","type":{"type":"text"}}"#)] {
            let registry = try load([bad], [facts("")])
            #expect(registry.stories.map(\.id.value) == ["kit/good--fine"] && registry.issues.count == 1)
            #expect(ManagerState(registry: registry).tree.count == 1)
        }
        // The id of so deep a title is whatever the core derives; either refusal is fine, a crash is not.
        if let registry = try? load([story(args: "", title: deep, id: deepId)], []) { _ = ManagerState(registry: registry).tree }
    }

    @Test func whatTheTwoIndexesDisagreeOnIsReported() throws {
        let real = StoryRegistry([FixtureStories.self])
        var apple = real.appleIndex()
        apple.stories.removeAll { $0.id != Self.id }
        apple.stories[0].defaults["title"] = .boolean(true)
        apple.stories[0].defaults["count"] = nil
        let proxy = try StoryRegistry(index: real.index().encode(), appleIndex: apple.encode(), platforms: [.macOS]) { _ in AnyView(EmptyView()) }
        #expect(proxy.stories.map(\.id) == [Self.id])
        #expect(proxy.issues.count == real.stories.count - 1 + 2)
        let instance = StoryInstance(proxy.stories[0], log: ActionLog(), telemetry: RenderTelemetry())
        #expect(instance.args["title"]?.spec.isEditable == false)
        #expect(instance.args["size"]?.spec.isEditable == true)
    }

    @Test func anotherBuildKeepsWhatStillFits() throws {
        let store = MemoryStore()
        let state = ManagerState(registry: try remote(), store: store)
        state.selected = Self.id
        state.environment.localeIdentifier = "ar_SA"
        state.set("title", .text("Kept"))
        state.set("size", .enumCase("large"))
        state.set("count", .integer(7))

        state.replace(registry: try remote())
        #expect(state.current?.args.overrides.count == 3)
        #expect(state.undoStack.count == 3)

        state.replace(registry: try remote([ChangedStories.self]))
        #expect(state.selected == Self.id)
        #expect(state.current?.args["title"]?.current == .text("Kept"))
        #expect(state.current?.args["size"]?.current == .integer(3))
        #expect(state.environment.localeIdentifier == "ar_SA")
        #expect(state.current?.environment.localeIdentifier == "ar_SA")
        #expect(state.undoStack.map(\.name) == ["title", "size"])
        #expect(state.notices.contains { $0.contains("size") })
    }

    @Test func aStoryThatWentAwayMovesTheSelection() throws {
        let state = ManagerState(registry: try remote())
        state.selected = try StoryId("fixtures/badge--loading")
        state.replace(registry: try remote([ChangedStories.self]))
        #expect(state.selected == Self.id)
        #expect(state.notices.contains { $0.contains("fixtures/badge--loading") })
    }
}
