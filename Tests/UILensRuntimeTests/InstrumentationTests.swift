import SwiftUI
import Testing
import UILensCore
@testable import UILensRuntime

@MainActor
private enum InteractiveStories: UILensStoriesType {
    static let title = "Fixtures/Interactive"
    static var performed = 0
    static var stories: [Story] {
        Story("Named") { s in
            s.interaction("expand", watch: .milliseconds(400)) { performed += 1 }
            s.interaction("collapse", watch: .seconds(-1)) {}
            return swiftUI { let _ = s.countBody(); EmptyView() }
        }
        Story("Twice") { s in
            s.interaction("expand") {}
            s.interaction("expand") {}
            s.interaction("") {}
            return swiftUI { EmptyView() }
        }
    }
}

@MainActor
@Suite("What a story declares for the profiler", .serialized)
struct InstrumentationTests {
    @Test func interactionsAreListedAndNotPerformed() throws {
        let registry = StoryRegistry([InteractiveStories.self])
        let story = try #require(registry.story(StoryId("fixtures/interactive--named")))
        #expect(story.problems.isEmpty)
        #expect(story.apple.interactions == ["expand", "collapse"])
        let declared = StoryInstance(story, log: ActionLog(), telemetry: RenderTelemetry()).instrumentation
        #expect(declared.interactions.map(\.watch) == [.milliseconds(400), .zero])
        #expect(InteractiveStories.performed == 0)
        #expect(declared.bodyEvaluations == nil)
    }

    @Test func anUnusableDeclarationIsAProblemOfTheStory() throws {
        let story = try #require(StoryRegistry([InteractiveStories.self]).story(StoryId("fixtures/interactive--twice")))
        #expect(story.apple.interactions == ["expand"])
        #expect(story.problems.contains { $0.contains("\"expand\" twice") } && story.problems.contains { $0.contains("without a name") })
    }

    @Test func anIndexWithoutInteractionsStillReads() throws {
        let info = AppleStoryInfo(id: try StoryId("a--b"), source: .swiftui, platforms: [.macOS])
        let json = try JSONEncoder().encode(info)
        #expect(!String(decoding: json, as: UTF8.self).contains("interactions"))
        #expect(try JSONDecoder().decode(AppleStoryInfo.self, from: json).interactions == nil)
    }
}
