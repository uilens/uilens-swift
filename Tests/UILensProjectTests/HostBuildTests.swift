#if os(macOS)
import Foundation
import os
import Testing
import UILensCore
import UILensProtocol
import UILensWatch
@testable import UILensProject

@Suite("Host builds") struct HostBuildTests {
    @Test func cachedSDKMustStillBeCompatible() throws {
        let sandbox = try Sandbox()
        let sdk = try Fixture.sdk(in: sandbox)
        try sdk.install(in: sandbox.url)
        #expect(BundledSDK.installed(in: sandbox.url) == sdk.info)

        let file = PreviewTemplate.sdkPath + "/sdk.json"
        var invalid = sdk.info
        invalid.protocol = "\(ProtocolVersion.current.major + 1).0"
        try JSONEncoder().encode(invalid).write(to: sandbox.url.appendingPathComponent(file))
        #expect(BundledSDK.installed(in: sandbox.url) == nil)
        invalid = sdk.info
        invalid.sha256 = "truncated"
        try JSONEncoder().encode(invalid).write(to: sandbox.url.appendingPathComponent(file))
        #expect(BundledSDK.installed(in: sandbox.url) == nil)
    }

    @Test func theKeyCoversEveryInput() throws {
        let sandbox = try Sandbox()
        let builder = try Fixture.hosted(in: sandbox)
        try sandbox.write(["Local/Package.swift": "", "Local/Sources/L.swift": "1"])
        func inputs(_ project: Project? = nil, _ configuration: HostProcess.Configuration = .debug, toolchain: String = "6.4", sdk: String = "a", protocolVersion: ProtocolVersion = .current) throws -> BuildInputs {
            try BuildInputs(project: project ?? builder.project, configuration: configuration, toolchain: toolchain, sdk: sdk, packages: [sandbox.url.appendingPathComponent("Local")], protocolVersion: protocolVersion)
        }
        let base = try inputs()
        #expect(try inputs() == base)
        var config = builder.project.config
        config.host = .swiftPM(package: "UILensPreview", product: "Other")
        let mac = HostTarget.xcode(container: "UILensPreview/A.xcodeproj", scheme: "A", platform: .macOS, bundleId: "a.b", productName: nil)
        let phone = HostTarget.xcode(container: "UILensPreview/A.xcodeproj", scheme: "A", platform: .iOS, bundleId: "a.b", productName: nil)
        func hosted(_ host: HostTarget) -> Project { config.host = host; return Project(root: builder.project.root, config: config) }
        #expect(try inputs(hosted(config.host)).changes(since: base) == ["the host target"])
        #expect(try inputs(hosted(mac)).target != inputs(hosted(phone)).target)
        #expect(try inputs(nil, .optimized).changes(since: base) == ["the configuration"])
        #expect(try inputs(toolchain: "6.5").changes(since: base) == ["the toolchain"])
        #expect(try inputs(sdk: "b").changes(since: base) == ["the UILens SDK"])
        #expect(try inputs(protocolVersion: ProtocolVersion(9, 0)).changes(since: base) == ["the protocol"])
        try sandbox.write(["Kit/Package.resolved": "{}"])
        #expect(try inputs().changes(since: base) == ["dependencies"])
        try FileManager.default.removeItem(at: sandbox.url.appendingPathComponent("Kit/Package.resolved"))
        for path in ["Kit/Sources/Kit/Kit.swift", "Kit/Sources/Kit/New.swift", "Kit/UILensPreview/Sources/KitPreview/main.swift", "Local/Sources/L.swift"] {
            let before = try inputs()
            try sandbox.write([path: "// \(UUID())\n"])
            #expect(try inputs().changes(since: before) == ["sources"], "\(path)")
        }
        let before = try inputs()
        try sandbox.write(["Kit/Tests/T.swift": "", "Kit/README.md": "", "Kit/Sources/Kit/.build/x": ""])
        #expect(try inputs() == before, "files the host is not built from count")
    }

    @Test func buildsOnceAndNoticesAMissingHost() async throws {
        let sandbox = try Sandbox()
        let builder = try Fixture.hosted(in: sandbox)
        let project = try sandbox.snapshot(of: "Kit")
        let lines = OSAllocatedUnfairLock<[String]>(initialState: [])
        let first = await builder.build { line in lines.withLock { $0.append(line) } }
        guard case .executable(let host)? = first.artifact else { Issue.record("\(first.result.output)"); return }
        #expect(!first.reused && first.command.hasPrefix("xcrun swift build --package-path ") && lines.withLock { $0.count } > 1)
        #expect(await Command.run([host.path]).output.contains("42"))
        #expect(try sandbox.snapshot(of: "Kit") == project, "a build wrote into the project")
        let second = await builder.build()
        #expect(second.reused && second.artifact == first.artifact && second.command == first.command)
        try FileManager.default.removeItem(at: host)
        let third = await builder.build()
        #expect(!third.reused && FileManager.default.isExecutableFile(atPath: host.path))
        // Another file in its place is not the host that was built.
        try Data("#!/bin/sh\n".utf8).write(to: host)
        #expect(await !builder.build().reused)

        try sandbox.write(["Kit/Sources/Kit/Kit.swift": "public let answer = 43\n"])
        #expect(await !builder.build().reused)
        #expect(await Command.run([host.path]).output.contains("43"))
        try builder.clean()
        #expect(!sandbox.exists("cache"))
    }

    @Test func aFailedBuildNamesFileAndLineAndIsNotRemembered() async throws {
        let sandbox = try Sandbox()
        let builder = try Fixture.hosted(in: sandbox)
        try sandbox.write(["Kit/Sources/Kit/Kit.swift": "public let answer = 42\nlet wrong: Int = \"text\"\n"])
        for _ in 0..<2 {
            let outcome = await builder.build()
            #expect(outcome.artifact == nil && !outcome.reused && !outcome.needsDownload)
            let error = try #require(outcome.diagnostics.first)
            #expect(error.file.hasSuffix("Kit/Sources/Kit/Kit.swift") && error.line == 2 && error.message.contains("String"))
        }
    }

    @Test func namesAPackageItMayNotDownload() async throws {
        let sandbox = try Sandbox()
        let builder = try Fixture.hosted(in: sandbox)
        let manifest = try sandbox.read("Kit/UILensPreview/Package.swift")
        try sandbox.write(["Kit/UILensPreview/Package.swift": manifest.replacingOccurrences(of: "dependencies: [.package(name", with: "dependencies: [.package(url: \"https://example.invalid/far.git\", from: \"1.0.0\"), .package(name")])
        let outcome = await builder.build()
        #expect(outcome.artifact == nil && outcome.needsDownload)
        #expect(outcome.result.output.contains("https://example.invalid/far.git") && outcome.result.output.contains("--resolve"))
        // `swift test` would fetch it without a word.
        let refused = await #expect(throws: ProjectError.self) { try await builder.tests() }
        #expect(refused?.needsDownload == true && refused?.message.contains("https://example.invalid/far.git") == true)
    }

    /// SwiftPM fetches a newly pinned version by itself, also when it may not choose versions.
    @Test func asksAgainWhenAnotherVersionIsPinned() async throws {
        let sandbox = try Sandbox()
        var builder = try Fixture.hosted(in: sandbox)
        func release(_ version: String) async throws {
            try sandbox.write(["Far/Package.swift": "// swift-tools-version: 6.0\nimport PackageDescription\nlet package = Package(name: \"Far\", products: [.library(name: \"Far\", targets: [\"Far\"])], targets: [.target(name: \"Far\")])\n",
                               "Far/Sources/Far/Far.swift": "public let far = \"\(version)\"\n"])
            let git = ["git", "-C", sandbox.url.appendingPathComponent("Far").path, "-c", "user.name=t", "-c", "user.email=t@localhost", "-c", "commit.gpgsign=false", "-c", "tag.gpgsign=false", "-c", "core.hooksPath=/dev/null"]
            for step in [["init", "-q"], ["add", "-A"], ["commit", "-qm", version], ["tag", version]] {
                let result = await Command.run(git + step)
                #expect(result.succeeded, "\(result.output)")
            }
        }
        try await release("1.0.0")
        let address = sandbox.url.appendingPathComponent("Far").absoluteURL.absoluteString
        let manifest = try sandbox.read("Kit/UILensPreview/Package.swift")
        try sandbox.write(["Kit/UILensPreview/Package.swift": manifest.replacingOccurrences(of: "dependencies: [.package(name", with: "dependencies: [.package(url: \"\(address)\", from: \"1.0.0\"), .package(name")
            .replacingOccurrences(of: "dependencies: [.product(", with: "dependencies: [.product(name: \"Far\", package: \"Far\"), .product("),
                           "Kit/UILensPreview/Sources/KitPreview/main.swift": "import Far\nimport Kit\nprint(far, answer)\n"])
        #expect(await builder.build().needsDownload)
        builder.resolves = true
        let first = await builder.build()
        guard case .executable(let host)? = first.artifact else { Issue.record("\(first.result.output)"); return }
        #expect(await Command.run([host.path]).output.contains("1.0.0 42"))
        builder.resolves = false
        #expect(await builder.build().reused)
        try sandbox.write(["Kit/Sources/Kit/Kit.swift": "public let answer = 43\n"])
        #expect(await builder.build().artifact != nil, "asked again although nothing new is needed")

        // What a pull brings: another version in Package.resolved.
        try await release("1.1.0")
        let revision = await Command.run(["git", "-C", sandbox.url.appendingPathComponent("Far").path, "rev-parse", "1.1.0"]).output.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved = "Kit/UILensPreview/Package.resolved"
        let pinned = try sandbox.read(resolved)
        try sandbox.write([resolved: pinned.replacingOccurrences(of: "\"1.0.0\"", with: "\"1.1.0\"").replacing(/"revision" : "[0-9a-f]{40}"/, with: "\"revision\" : \"\(revision)\"")])
        let refused = await builder.build()
        #expect(refused.artifact == nil && refused.needsDownload && refused.command.isEmpty, "\(refused.result.output)")
        await #expect(throws: ProjectError.self) { try await builder.tests() }
        builder.resolves = true
        #expect(await builder.build().artifact != nil)
        #expect(await Command.run([host.path]).output.contains("1.1.0 43"))
    }

    /// Another toolchain may put its products elsewhere and leave the old host in place.
    @Test func doesNotTakeTheHostOfAnotherToolchain() async throws {
        let sandbox = try Sandbox()
        let builder = try Fixture.hosted(in: sandbox)
        try sandbox.write(["old/KitPreview": "#!/bin/sh\necho old\n"])
        let old = sandbox.url.appendingPathComponent("old/KitPreview")
        let inputs = try BuildInputs(project: builder.project, configuration: .debug, toolchain: "Swift 5", sdk: "none", packages: [])
        try #require(BuildRecord(artifact: old, inputs: inputs, packages: [])).save(sandbox.url.appendingPathComponent("cache/macOS-debug.json"))
        let outcome = await builder.build()
        #expect(outcome.artifact != nil && outcome.artifact != .executable(old))
    }

    @Test func followsLinksAndNoticesWhatChangesBehindThem() throws {
        let sandbox = try Sandbox()
        let builder = try Fixture.hosted(in: sandbox)
        try sandbox.write(["Shared/Deep/S.swift": "1", "One.swift": "1"])
        let sources = sandbox.url.appendingPathComponent("Kit/Sources/Kit"), fm = FileManager.default
        try fm.createSymbolicLink(at: sources.appendingPathComponent("Shared"), withDestinationURL: sandbox.url.appendingPathComponent("Shared"))
        try fm.createSymbolicLink(at: sources.appendingPathComponent("One.swift"), withDestinationURL: sandbox.url.appendingPathComponent("One.swift"))
        try fm.createSymbolicLink(at: sandbox.url.appendingPathComponent("Shared/Deep/Circle"), withDestinationURL: sandbox.url.appendingPathComponent("Shared"))
        try fm.createSymbolicLink(atPath: sources.appendingPathComponent("Nowhere").path, withDestinationPath: "missing")
        func inputs() throws -> BuildInputs { try BuildInputs(project: builder.project, configuration: .debug, toolchain: "6.4", sdk: "a", packages: []) }
        for path in ["Shared/Deep/S.swift", "One.swift"] {
            let before = try inputs()
            #expect(try inputs() == before)
            try sandbox.write([path: "// \(UUID())\n"])
            #expect(try inputs().changes(since: before) == ["sources"], "\(path)")
        }
    }

    @Test func renamingADirectoryLinkInvalidatesTheSourceFingerprint() throws {
        let sandbox = try Sandbox(), fm = FileManager.default
        let builder = try Fixture.hosted(in: sandbox)
        try sandbox.write(["Shared/Deep/S.swift": "1"])
        let sources = sandbox.url.appendingPathComponent("Kit/Sources/Kit")
        let link = sources.appendingPathComponent("First")
        try fm.createSymbolicLink(at: link, withDestinationURL: sandbox.url.appendingPathComponent("Shared"))
        func inputs() throws -> BuildInputs {
            try BuildInputs(project: builder.project, configuration: .debug, toolchain: "6.4", sdk: "a", packages: [])
        }
        let before = try inputs()
        try fm.moveItem(at: link, to: sources.appendingPathComponent("Second"))
        #expect(try inputs().changes(since: before) == ["sources"])
    }

    @Test func testsRunWithoutWritingIntoTheProject() async throws {
        let sandbox = try Sandbox()
        let builder = try Fixture.hosted(in: sandbox)
        let manifest = try sandbox.read("Kit/UILensPreview/Package.swift"), end = try #require(manifest.range(of: "targets: ["))
        try sandbox.write(["Kit/UILensPreview/Package.swift": manifest.replacingCharacters(in: end, with: "targets: [.testTarget(name: \"SmokeTests\"), "),
                           "Kit/UILensPreview/Tests/SmokeTests/T.swift": "import Testing\n@Test func holds() {}\n"])
        let project = try sandbox.snapshot(of: "Kit")
        let tests = try await builder.tests()
        let found = try await tests.source.discover()
        #expect("\(found)".contains("holds"))
        #expect(try sandbox.snapshot(of: "Kit") == project, "the tests were built inside the project")
        #expect(sandbox.exists("cache/tests/build") && tests.goldens.lastPathComponent == "Goldens")
    }

    @Test func cancellingStopsTheBuild() async throws {
        let sandbox = try Sandbox()
        let builder = try Fixture.hosted(in: sandbox)
        // The manifest runs as a program: this one never ends by itself.
        let manifest = try sandbox.read("Kit/UILensPreview/Package.swift")
        try sandbox.write(["Kit/UILensPreview/Package.swift": manifest.replacingOccurrences(of: "import PackageDescription\n", with: "import PackageDescription\nimport Foundation\nsleep(300)\n")])
        let build = Task { await builder.build() }
        try await Task.sleep(for: .seconds(2))
        let started = ContinuousClock.now
        build.cancel()
        let outcome = await build.value
        #expect(outcome.artifact == nil && outcome.result.output.contains("Cancelled"))
        #expect(started.duration(to: .now) < .seconds(30))
        #expect(BuildRecord.load(builder.buildDirectory.appendingPathComponent("macOS-debug.json")) == nil)
    }

    @Test func refusesNamesThatWouldBeOptionsOrPaths() async throws {
        let sandbox = try Sandbox()
        let root = try Fixture.hosted(in: sandbox).project.root
        for host in [HostTarget.swiftPM(package: "UILensPreview", product: "--help"), .swiftPM(package: "UILensPreview", product: "../x"), .swiftPM(package: "..", product: "KitPreview"),
                     .xcode(container: "../A.xcodeproj", scheme: "A", platform: .macOS, bundleId: "a.b", productName: nil), .xcode(container: "UILensPreview", scheme: "-x", platform: .macOS, bundleId: "a.b", productName: nil)] {
            var builder = HostBuilder(project: Project(root: root, config: ProjectConfig(name: "Kit", host: host, watch: ["."])))
            builder.buildDirectory = sandbox.url.appendingPathComponent("cache")
            let outcome = await builder.build()
            #expect(outcome.artifact == nil && outcome.command.isEmpty, "\(host)")
        }
    }

    @Test func quotesTheCommandForAShell() {
        #expect(HostBuilder.shell(["swift", "build", "My Kit's", "a=b"]) == "swift build 'My Kit'\\''s' a=b")
    }
}
#endif
