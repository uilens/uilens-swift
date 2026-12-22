import Foundation
import Testing
@testable import UILensCore

@Suite("Story identity")
struct IdentityTests {
    @Test(arguments: [
        ("PrimaryButton", "primary-button"), ("Primary button", "primary-button"), ("Design System", "design-system"),
        ("HTTP2Server", "http2-server"), ("  Card / ", "card"), ("Ünïcode Name", "ünïcode-name"), ("v2Beta", "v2-beta"),
    ])
    func slugMatchesKMP(input: String, expected: String) throws {
        #expect(try slug(input) == expected)
    }

    @Test func slugNeedsALetterOrDigit() {
        #expect(throws: ModelError.self) { try slug("--- ") }
    }

    @Test func idDerivesFromTitleAndName() throws {
        let title = try TitlePath.parse("Design System / Buttons/PrimaryButton")
        #expect(title.segments == ["Design System", "Buttons", "PrimaryButton"])
        #expect(try StoryId.of(title, "Default").value == "design-system/buttons/primary-button--default")
    }

    @Test func idIsStableAcrossLabelsAndOrder() throws {
        let meta = try StoriesMeta(title: "Design System/Button", tags: ["component"])
        let a = try StoryEntry(meta: meta, name: "Default")
        let b = try StoryEntry(meta: meta, name: "Default", tags: ["extra"])
        #expect(a.id == b.id)
        #expect(b.tags == ["component", "extra"])
    }

    @Test func invalidTitlesAreRejected() {
        #expect(throws: ModelError.self) { try TitlePath.parse("") }
        #expect(throws: ModelError.self) { try TitlePath.parse("A//B") }
        #expect(throws: ModelError.self) { try TitlePath(["A/B"]) }
    }

    @Test func statesAreSlugs() throws {
        #expect(try StoryState.custom("offline").isCustom)
        #expect(!StoryState.loading.isCustom)
        #expect(throws: ModelError.self) { try StoryState.custom("Offline Mode") }
    }

    @Test func viewportBounds() throws {
        #expect(try Viewport(width: 390, height: 844, density: 3).description == "390×844 @3x")
        #expect(throws: ModelError.self) { try Viewport(width: 0, height: 10) }
        #expect(throws: ModelError.self) { try Viewport(width: 10, height: 10, density: 5) }
    }
}

@Suite("Index schema 1 compatibility with UILens KMP")
struct IndexTests {
    func sample() throws -> Data {
        let url = try #require(Bundle.module.url(forResource: "kmp-sample-index", withExtension: "json", subdirectory: "Resources"))
        return try Data(contentsOf: url)
    }

    @Test func decodesTheKMPSample() throws {
        let index = try StoryIndex.decode(sample())
        #expect(index.stories.count > 3)
        let first = try #require(index.stories.first)
        #expect(first.id.value == "design-system/button--default")
        #expect(first.args.map(\.name) == ["text", "variant", "enabled"])
        #expect(first.args[1].type == .enumeration(options: ["Primary", "Secondary", "Danger"]))
        #expect(first.args[1].control == .select)
    }

    /// Re-encoding must give the same JSON value as KMP wrote, so KMP can read our index.
    @Test func roundTripsToTheSameJSONValue() throws {
        let original = try sample()
        let reencoded = try StoryIndex.decode(original).encode()
        let a = try JSONSerialization.jsonObject(with: original) as! NSDictionary
        let b = try JSONSerialization.jsonObject(with: reencoded) as! NSDictionary
        #expect(a == b)
    }

    @Test func rejectsOtherSchemaVersions() {
        #expect(throws: UnsupportedSchemaVersion(found: 2)) { try StoryIndex.decode(Data(#"{"schemaVersion":2,"stories":"x"}"#.utf8)) }
        #expect(throws: UnsupportedSchemaVersion(found: nil)) { try StoryIndex.decode(Data(#"{"stories":[]}"#.utf8)) }
        #expect(throws: UnsupportedSchemaVersion(found: nil)) { try StoryIndex.decode(Data(#"{"schemaVersion":"1","stories":[]}"#.utf8)) }
    }

    @Test func rejectsAnIdThatDoesNotMatchItsTitle() {
        let json = #"{"schemaVersion":1,"stories":[{"title":["A"],"name":"B","id":"a--c"}]}"#
        #expect(throws: DecodingError.self) { try StoryIndex.decode(Data(json.utf8)) }
    }

    @Test func rejectsRepeatedIds() throws {
        let entry = try StoryEntry(title: TitlePath(["A"]), name: "B")
        #expect(throws: ModelError.self) { try StoryIndex(stories: [entry, entry]) }
    }

    @Test func rangeControlRoundTrips() throws {
        let spec = try ArgSpec(name: "radius", type: .decimal, control: Control.range(0, 16, step: 1))
        let data = try JSONEncoder().encode(spec)
        #expect(String(decoding: data, as: UTF8.self).contains(#""type":"range""#))
        #expect(try JSONDecoder().decode(ArgSpec.self, from: data) == spec)
    }
}

@Suite("Typed args")
struct ArgTests {
    @Test func controlMustAcceptItsType() throws {
        #expect(throws: ModelError.self) { try ArgSpec(name: "x", type: .text, control: .switch) }
        #expect(throws: ModelError.self) { try ArgSpec(name: " ", type: .text) }
        #expect(throws: ModelError.self) { try Control.range(5, 1, step: 1) }
        #expect(throws: ModelError.self) { try ArgType.enumeration(["a", "a"]) }
        #expect(try ArgSpec(name: "x", type: .other(typeName: "Model")).control == .readOnly)
    }

    @Test func validationAcceptsMatchingValues() throws {
        let decimal = try ArgSpec(name: "d", type: .decimal)
        #expect(try decimal.validate(.integer(3)) == .decimal(3))
        let options = try ArgSpec(name: "e", type: .enumeration(["Primary", "Danger"]))
        #expect(try options.validate(.enumCase("Danger")) == .enumCase("Danger"))
    }

    @Test func validationRejectsWithAReason() throws {
        let text = try ArgSpec(name: "title", type: .text)
        #expect(throws: ArgRejected(arg: "title", reason: "a text arg cannot take a boolean")) { try text.validate(.boolean(true)) }
        let options = try ArgSpec(name: "e", type: .enumeration(["Primary"]))
        #expect(throws: ArgRejected.self) { try options.validate(.enumCase("Ghost")) }
        let ranged = try ArgSpec(name: "r", type: .integer, control: Control.range(0, 10, step: 1))
        #expect(throws: ArgRejected(arg: "r", reason: "11 is outside 0…10")) { try ranged.validate(.integer(11)) }
        let fixed = try ArgSpec(name: "f", type: .text, control: .readOnly)
        #expect(throws: ArgRejected(arg: "f", reason: "the arg is read-only")) { try fixed.validate(.text("x")) }
        let decimal = try ArgSpec(name: "d", type: .decimal)
        #expect(throws: ArgRejected.self) { try decimal.validate(.decimal(.nan)) }
    }

    @Test func colorsParseAndPrint() throws {
        let c = try #require(RGBAColor(hex: "#0873E0"))
        #expect(c.hex == "#0873E0")
        #expect(RGBAColor(hex: "80FF0000")?.alpha ?? 0 > 0.49)
        #expect(RGBAColor(hex: "nope") == nil)
    }
}

@Suite("Manager snapshot")
struct SnapshotTests {
    @Test func readsAKMPSnapshotAndIgnoresUnknownKeys() throws {
        let json = #"""
        {"selected":"design-system/button--default","collapsed":[["Design System","Card"]],"tags":["component"],
         "canvas":{"design-system/button--default":{"background":"Checkerboard","grid":true,"gridStep":16,"position":"Left","zoom":200,"future":1}},
         "somethingNew":{"x":1}}
        """#
        var warnings: [String] = []
        let s = ManagerSnapshot.restore(Data(json.utf8)) { warnings.append($0) }
        #expect(warnings.isEmpty)
        let id = try StoryId("design-system/button--default")
        #expect(s.selected == id)
        #expect(s.collapsed == [["Design System", "Card"]])
        #expect(s.canvas[id]?.background == .checkerboard)
        #expect(s.canvas[id]?.zoom == 200)
        #expect(s.canvas[id]?.position == .left)
    }

    @Test func unreadableFileOnlyWarns() {
        var warnings: [String] = []
        let s = ManagerSnapshot.restore(Data("{".utf8)) { warnings.append($0) }
        #expect(s == ManagerSnapshot())
        #expect(warnings.count == 1)
    }

    @Test func extensionFieldsRoundTrip() throws {
        var s = ManagerSnapshot()
        let id = try StoryId("a--b")
        s.selected = id
        s.args[id] = ["title": SavedArg(spec: try ArgSpec(name: "title", type: .text), value: .text("Hi"))]
        s.variants[id] = ["Long": ["title": .text("A very long title")]]
        s.windowFrame = [10, 20, 1320, 860]
        let back = ManagerSnapshot.restore(try s.encoded()) { _ in Issue.record("unexpected warning") }
        #expect(back == s)
    }

    @Test func restoreKeepsOnlyCompatibleOverrides() throws {
        let text = try ArgSpec(name: "title", type: .text)
        let count = try ArgSpec(name: "count", type: .integer, control: Control.range(0, 5, step: 1))
        let saved: [String: SavedArg] = [
            "title": SavedArg(spec: text, value: .text("Kept")),
            "count": SavedArg(spec: try ArgSpec(name: "count", type: .integer), value: .integer(9)),
            "gone": SavedArg(spec: text, value: .text("x")),
        ]
        let report = SavedArg.restore(saved, against: [text, count])
        #expect(report.kept == ["title": .text("Kept")])
        #expect(report.dropped["count"] == "its declaration changed")
        #expect(report.dropped["gone"] == "the story no longer declares it")
    }
}

@Suite("Test events")
struct TestEventTests {
    @Test func jsonLinesRoundTrip() throws {
        let node = TestNode(id: TestId("Suite/test()"), name: "test()", parent: TestId("Suite"), stories: [try StoryId("a--b")])
        let events: [TestEvent] = [
            .discovered(nodes: [node]), .started(id: node.id),
            .finished(id: node.id, result: try TestResult(status: .failed, durationMillis: 12, message: "diff",
                                                          artifacts: [TestArtifact(role: .diff, path: "/tmp/d.png")])),
            .runFailed(message: "probe crashed"), .done,
        ]
        for event in events {
            let line = try event.jsonLine()
            #expect(!line.contains("\n"))
            #expect(try JSONDecoder().decode(TestEvent.self, from: Data(line.utf8)) == event)
        }
        #expect(try TestEvent.runFailed(message: "x").jsonLine().contains(#""type":"failed-to-run""#))
        #expect(throws: ModelError.self) { try TestResult(status: .running) }
    }
}
