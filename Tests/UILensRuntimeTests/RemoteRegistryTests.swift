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
