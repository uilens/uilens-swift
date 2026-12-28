#if os(macOS)
import Foundation
import Testing
import UILensCore
import UILensProtocol
import UILensWatch
@testable import UILensProject

private let hasXcode = FileManager.default.fileExists(atPath: "/usr/bin/xcodebuild") && ProcessInfo.processInfo.environment["DEVELOPER_DIR"] != "/Library/Developer/CommandLineTools"

@Suite("Onboarding an Xcode project", .enabled(if: hasXcode)) struct XcodeOnboardingTests {
    @Test func previewsAFrameworkWithoutEditingTheProject() async throws {
        let sandbox = try Sandbox()
        try sandbox.write(Fixture.xcode(), in: "Shop")
        let root = sandbox.url.appendingPathComponent("Shop"), sdk = try Fixture.sdk(in: sandbox)
        let detection = try await ProjectDetector(root: root).detect()
        #expect(detection.sources.map(\.name) == ["ShopUI"] && detection.sources[0].platforms == [.macOS] && detection.sources[0].minimums[.macOS] == "14.0")
        #expect(detection.notes.contains { $0.contains("app target (Shop)") })
        // xcodebuild itself may leave user state in the project.
        let original = try sandbox.snapshot(of: "Shop")
        let plan = try OnboardingPlan.make(for: detection, sdk: sdk)
        #expect(plan.changes.allSatisfy { $0.before == nil })
        try plan.apply()
        for (path, content) in original { #expect(try sandbox.snapshot(of: "Shop")[path] == content, "\(path) changed") }

        var builder = HostBuilder(project: try Project.load(root: root))
        builder.buildDirectory = sandbox.url.appendingPathComponent("cache")
        builder.sdk = sdk
        builder.jobs = 4
        let outcome = await builder.build()
        guard case .macApp(let app)? = outcome.artifact else { Issue.record("\(outcome.result.output.suffix(3000))"); return }
        #expect(FileManager.default.fileExists(atPath: app.path))
        #expect(await builder.build().reused)
        try sandbox.write(["Shop/ShopUI/View.swift": "import SwiftUI\n\nlet wrong: Int = \"\"\n"])
        let failed = await builder.build()
        #expect(failed.diagnostics.first?.file.hasSuffix("ShopUI/View.swift") == true && failed.diagnostics.first?.line == 3)
    }

    @Test func explainsThatAnAppCannotBeImported() async throws {
        let sandbox = try Sandbox()
        try sandbox.write(Fixture.xcode(frameworks: []), in: "Shop")
        let detection = try await ProjectDetector(root: sandbox.url.appendingPathComponent("Shop")).detect()
        #expect(detection.sources.isEmpty)
        #expect { try OnboardingPlan.make(for: detection, sdk: nil) } throws: { "\($0)".contains("cannot be imported into another program") }
    }

    @Test func choosesTheWorkspaceOfTheProjectsBesideIt() async throws {
        let sandbox = try Sandbox()
        var files = Fixture.xcode(frameworks: ["ShopUI", "ShopCharts"])
        files["Shop.xcworkspace/contents.xcworkspacedata"] = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<Workspace version = \"1.0\"><FileRef location = \"group:Shop.xcodeproj\"></FileRef><FileRef location = \"group:Kit\"></FileRef></Workspace>\n"
        for (path, text) in Fixture.package { files["Kit/\(path)"] = text }
        try sandbox.write(files, in: "Shop")
        let detection = try await ProjectDetector(root: sandbox.url.appendingPathComponent("Shop")).detect()
        #expect(detection.sources.map(\.name).sorted() == ["ShopCharts", "ShopUI", "SmallKit"])
        #expect { try OnboardingPlan.make(for: detection, sdk: nil) } throws: { "\($0)".contains("--target SmallKit") }
        let plan = try OnboardingPlan.make(for: detection, targets: ["ShopUI", "SmallKit"], sdk: nil)
        #expect(plan.config?.host == .xcode(container: "UILensPreview/ShopPreview.xcodeproj", scheme: "ShopPreview", platform: .macOS, bundleId: PlanBundle.id(plan), productName: nil))
    }
}

private enum PlanBundle {
    static func id(_ plan: OnboardingPlan) -> String { if case .xcode(_, _, _, let id, _)? = plan.config?.host { id } else { "" } }
}
#endif
