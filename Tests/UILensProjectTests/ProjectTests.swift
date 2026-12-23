#if os(macOS)
import Foundation
import Testing
@testable import UILensProject

@Suite("Project file") final class ProjectTests {
    private let sandbox: Sandbox
    init() throws { sandbox = try Sandbox() }

    private func directory(_ json: String?) throws -> URL {
        let url = sandbox.url.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try json.map { try Data($0.utf8).write(to: url.appendingPathComponent(ProjectConfig.fileName)) }
        return url
    }
    private let sample = #"{"schemaVersion":1,"name":"Kit","host":{"kind":"swiftpm","package":"UILensPreview","product":"KitPreview"},"watch":["Sources"]}"#

    @Test func roundTrips() throws {
        let project = try Project.load(root: directory(sample))
        #expect(project.config.host == .swiftPM(package: "UILensPreview", product: "KitPreview"))
        #expect(try JSONDecoder().decode(ProjectConfig.self, from: JSONEncoder().encode(project.config)) == project.config)
        let xcode = HostTarget.xcode(container: "A.xcodeproj", scheme: "P", platform: .iOS, bundleId: "a.b", productName: nil)
        #expect(try JSONDecoder().decode(HostTarget.self, from: JSONEncoder().encode(xcode)) == xcode)
    }
    @Test func namesTheMissingFileAndTheOtherVersion() throws {
        #expect(throws: ProjectError.self) { try Project.load(root: directory(nil)) }
        #expect(throws: ProjectError.self) { try Project.load(root: directory(sample.replacingOccurrences(of: "\"schemaVersion\":1", with: "\"schemaVersion\":9"))) }
        #expect(throws: ProjectError.self) { try Project.load(root: directory("{")) }
    }
    @Test func refusesPathsOutsideTheProject() throws {
        let root = try directory(sample)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("escape"), withDestinationURL: URL(fileURLWithPath: "/usr"))
        let project = try Project.load(root: root)
        for path in ["..", "../x", "/etc", "a/../../b", "escape/bin"] { #expect(throws: ProjectError.self) { try project.resolve(path) } }
        #expect(try project.resolve(".").path == project.root.path)
        #expect(try project.resolve("Sources").lastPathComponent == "Sources")
    }
    @Test func theIdFollowsTheDirectory() {
        let a = Project.id(for: URL(fileURLWithPath: "/tmp/a"))
        #expect(a == Project.id(for: URL(fileURLWithPath: "/tmp/a/")))
        #expect(a != Project.id(for: URL(fileURLWithPath: "/tmp/b")))
        #expect(a.count == 16)
    }
}
#endif
