#if os(macOS)
import Foundation
import Testing
import UILensCore
import UILensWatch
@testable import UILensProject

@Suite("Onboarding a Swift package") struct OnboardingTests {
    private struct Disk: Error {}

    private func plan(_ sandbox: Sandbox, _ files: [String: String] = Fixture.package) async throws -> OnboardingPlan {
        try sandbox.write(files, in: "Kit")
        let detection = try await ProjectDetector(root: sandbox.url.appendingPathComponent("Kit")).detect()
        return try .make(for: detection, sdk: Fixture.sdk(in: sandbox))
    }

    @Test func detectsWhatSwiftPMSays() async throws {
        let sandbox = try Sandbox()
        try sandbox.write(Fixture.package, in: "Kit")
        let before = try sandbox.snapshot()
        let detection = try await ProjectDetector(root: sandbox.url.appendingPathComponent("Kit")).detect()
        #expect(detection.name == "Small Kit")
        #expect(detection.sources.map(\.name) == ["SmallKit"])
        #expect(detection.sources[0].platforms == [.macOS, .iOS] && detection.sources[0].minimums[.iOS] == "17.0")
        #expect(try sandbox.snapshot() == before, "detection wrote something")
    }

    @Test func plansOnlyNewFilesAndTheIgnoreLines() async throws {
        let sandbox = try Sandbox()
        let plan = try await plan(sandbox)
        #expect(Set(plan.changes.map(\.path)) == [
            ".gitignore", "uilens.json", "UILensPreview/Package.swift", "UILensPreview/Sources/SmallKitPreview/PreviewApp.swift",
            "UILensPreview/Sources/SmallKitStories/PreviewStories.swift", "UILensPreview/Sources/SmallKitStories/ExampleStories.swift",
            "UILensPreview/Tests/SmallKitStoriesTests/StoriesTests.swift",
        ])
        #expect(plan.changes.filter { $0.before != nil }.map(\.path) == [".gitignore"])
        // The unrelated target is not part of what the host shows.
        #expect(plan.config?.watch == ["Sources/SmallKit", "Sources/Tokens", "UILensPreview/Sources"])
        #expect(!sandbox.exists("Kit/uilens.json") && !sandbox.exists("Kit/.uilens"), "a plan writes nothing")
    }

    @Test func gitAcceptsTheDiff() async throws {
        let sandbox = try Sandbox()
        var files = Fixture.package
        files[".gitignore"] = "a\nb\nc\nd\n.build"
        let plan = try await plan(sandbox, files)
        try Data(plan.diff.utf8).write(to: sandbox.url.appendingPathComponent("plan.diff"))
        #expect(await Command.run(["git", "init", "-q", sandbox.url.appendingPathComponent("Kit").path]).succeeded)
        let applied = await Command.run(["git", "-C", sandbox.url.appendingPathComponent("Kit").path, "apply", sandbox.url.appendingPathComponent("plan.diff").path])
        #expect(applied.succeeded, "\(applied.output)")
        for change in plan.changes { #expect(try sandbox.read("Kit/\(change.path)") == change.after) }
    }

    @Test func applyingTwiceChangesNothingAndRemovingRestores() async throws {
        let sandbox = try Sandbox()
        let first = try await plan(sandbox)
        let original = try sandbox.snapshot(of: "Kit")
        try first.apply()
        let applied = try sandbox.snapshot(of: "Kit")
        for (path, content) in original where path != ".gitignore" { #expect(applied[path] == content, "\(path) changed") }
        let root = sandbox.url.appendingPathComponent("Kit")
        let second = try OnboardingPlan.existing(root: root, sdk: Fixture.sdk(in: sandbox))
        #expect(second.isEmpty)
        try second.apply()
        #expect(try sandbox.snapshot(of: "Kit") == applied)
        try OnboardingPlan.removal(root: root).apply()
        #expect(try sandbox.snapshot(of: "Kit") == original)
    }

    @Test func removalKeepsWhatAPersonWrote() async throws {
        let sandbox = try Sandbox()
        try await plan(sandbox).apply()
        let example = "Kit/UILensPreview/Sources/SmallKitStories/ExampleStories.swift", own = "Kit/UILensPreview/Sources/SmallKitStories/Mine.swift"
        try sandbox.write([example: "// changed\n", own: "// mine\n"])
        // The record lies in the project: a changed one must not turn into a tool for deleting files.
        let record = OnboardingRecord.path
        try sandbox.write(["Kit/\(record)": try sandbox.read("Kit/\(record)").replacingOccurrences(of: "\"created\" : {", with: "\"created\" : {\n" + ["Package.swift", "UILensPreview/../Package.swift"].map { "\"\($0)\" : \"\(OnboardingRecord.hash(Fixture.package["Package.swift"]!))\"," }.joined())])
        // Left by a test run.
        try sandbox.write(["Kit/.uilens/artifacts/a.png": "", "Kit/.uilens/captures/b.png": ""])
        let plan = try OnboardingPlan.removal(root: sandbox.url.appendingPathComponent("Kit"))
        #expect(plan.notes.count == 2)
        try plan.apply()
        #expect(try sandbox.read(example) == "// changed\n")
        #expect(sandbox.exists(own) && sandbox.exists("Kit/Package.swift"))
        #expect(!sandbox.exists("Kit/uilens.json") && !sandbox.exists("Kit/.uilens") && !sandbox.exists("Kit/UILensPreview/Tests"))
    }

    @Test(arguments: 0..<6) func aFailedApplyLeavesNothingBehind(failsAt: Int) async throws {
        let sandbox = try Sandbox()
        let plan = try await plan(sandbox)
        let original = try sandbox.snapshot(of: "Kit")
        var written = 0
        #expect(throws: ProjectError.self) {
            try plan.apply { data, url in
                guard written < failsAt else { throw Disk() }
                written += 1
                try data.write(to: url, options: .withoutOverwriting)
            }
        }
        #expect(written == failsAt)
        #expect(try sandbox.snapshot(of: "Kit") == original)
    }

    @Test func overwritesNothing() async throws {
        let sandbox = try Sandbox()
        var files = Fixture.package
        files["UILensPreview/Package.swift"] = "// mine\n"
        await #expect { try await plan(sandbox, files) } throws: { "\($0)".contains("UILensPreview/Package.swift") }
        #expect(try sandbox.read("Kit/UILensPreview/Package.swift") == "// mine\n")
    }

    @Test func refusesAPlanThatIsOutOfDate() async throws {
        let sandbox = try Sandbox()
        let plan = try await plan(sandbox)
        try sandbox.write(["Kit/.gitignore": "edited meanwhile\n"])
        #expect(throws: ProjectError.self) { try plan.apply() }
        #expect(try sandbox.read("Kit/.gitignore") == "edited meanwhile\n" && !sandbox.exists("Kit/uilens.json"))
    }

    @Test(arguments: ["UILensPreview", ".uilens", ".gitignore"]) func writesThroughNoLinkOutOfTheProject(link: String) async throws {
        let sandbox = try Sandbox()
        try sandbox.write(["outside/keep.txt": "keep\n", "outside/sdk/UILensSwift/keep.txt": "keep\n"])
        var files = Fixture.package
        files[".gitignore"] = nil
        try sandbox.write(files, in: "Kit")
        try FileManager.default.createSymbolicLink(at: sandbox.url.appendingPathComponent("Kit/\(link)"), withDestinationURL: sandbox.url.appendingPathComponent(link == ".gitignore" ? "outside/new" : "outside"))
        let before = try sandbox.snapshot(of: "outside")
        await #expect(throws: ProjectError.self) { try await plan(sandbox, files).apply() }
        #expect(try sandbox.snapshot(of: "outside") == before)
        #expect(!sandbox.exists("Kit/uilens.json"))
    }

    @Test func explainsWhatStopsIt() async throws {
        let sandbox = try Sandbox()
        func message(_ files: [String: String], _ directory: String) async throws -> String {
            try sandbox.write(files, in: directory)
            do {
                let detection = try await ProjectDetector(root: sandbox.url.appendingPathComponent(directory)).detect()
                _ = try OnboardingPlan.make(for: detection, sdk: nil)
                return "no error"
            } catch { return "\(error)" }
        }
        func manifest(_ body: String) -> String { "// swift-tools-version: 6.0\nimport PackageDescription\nlet package = Package(name: \"P\", \(body))\n" }
        let sources = ["Sources/A/A.swift": "", "Sources/B/B.swift": ""]

        let nested = try await message(Fixture.package.reduce(into: [:]) { $0["deep/\($1.key)"] = $1.value }, "empty")
        #expect(nested.contains("No Package.swift") && nested.contains("empty/deep"))
        #expect(try await message(sources.merging(["Package.swift": manifest("targets: [.target(name: \"A\"), .target(name: \"B\")]")]) { $1 }, "no-library").contains("no library product"))
        let several = manifest("products: [.library(name: \"A\", targets: [\"A\"]), .library(name: \"B\", targets: [\"B\"])], targets: [.target(name: \"A\"), .target(name: \"B\")]")
        #expect(try await message(sources.merging(["Package.swift": several]) { $1 }, "several").contains("--target B"))
        #expect(try await message(["Package.swift": "// swift-tools-version: 6.0\nimport PackageDescription\nlet package = Pakage()\n"], "broken").contains("Package.swift:3"))
        #expect(try await message(["A.xcodeproj/project.pbxproj": "", "B.xcodeproj/project.pbxproj": ""], "two").contains("--container B.xcodeproj"))
        await #expect(throws: ProjectError.self) { try await ProjectDetector(root: sandbox.url.appendingPathComponent("nowhere")).detect() }
    }

    @Test func theSDKCopyFollowsItsHash() throws {
        let sandbox = try Sandbox()
        var sdk = try Fixture.sdk(in: sandbox)
        try sandbox.write(["Kit/Package.swift": ""])
        let root = sandbox.url.appendingPathComponent("Kit")
        #expect(try sdk.install(in: root))
        #expect(try !sdk.install(in: root))
        sdk.info.sha256 = String(repeating: "b", count: 64)
        #expect(try sdk.install(in: root))
        #expect(BundledSDK.installed(in: root) == sdk.info)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(".uilens/sdk").path) == ["UILensSwift"])
        #expect(throws: ProjectError.self) { try BundledSDK.locate(environment: [BundledSDK.variable: "/nowhere"]) }
    }

    @Test @MainActor func theWindowGoesTheSameWay() async throws {
        let sandbox = try Sandbox()
        try sandbox.write(Fixture.package, in: "Kit")
        let flow = OnboardingFlow(sdk: try Fixture.sdk(in: sandbox), buildDirectory: sandbox.url.appendingPathComponent("cache"))
        func settle() async throws { while flow.isWorking { try await Task.sleep(for: .milliseconds(20)) } }
        flow.choose(sandbox.url.appendingPathComponent("Kit"))
        try await settle()
        #expect(flow.phase == .reviewing && flow.problem == nil && flow.plan?.isEmpty == false)
        #expect(!sandbox.exists("Kit/uilens.json"))
        flow.apply()
        try await settle()
        #expect(flow.phase == .ready && sandbox.exists("Kit/uilens.json"))
        // The generated package compiles as it is.
        flow.build()
        try await settle()
        #expect(flow.phase == .built, "\(flow.problem ?? "") \(flow.output.joined(separator: "\n"))")
        try sandbox.write(["Kit/Sources/SmallKit/Badge.swift": "let broken: Int = \"\"\n"])
        flow.build()
        try await settle()
        #expect(flow.phase == .ready && flow.diagnostics.first?.file.hasSuffix("SmallKit/Badge.swift") == true && flow.diagnostics.first?.line == 1)
        flow.choose(sandbox.url.appendingPathComponent("Kit"))
        try await settle()
        #expect(flow.phase == .ready && flow.plan == nil, "a connected project needs no plan")
    }
}
#endif
