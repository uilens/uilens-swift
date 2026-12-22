#if os(macOS)
import Foundation
import UILensProtocol
import UILensTestProbe
import UILensWatch

/// The tests of a project's preview target, ready to be found and run.
public struct HostTests: Sendable {
    public var source: any TestSource
    public var goldens: URL
    public init(source: any TestSource, goldens: URL) { (self.source, self.goldens) = (source, goldens) }
}

extension HostBuilder {
    /// Prepares the tests that belong to the host; nothing is compiled until they are looked for.
    /// Downloads are refused like those of a build, which `swift test` alone would not do.
    /// - Parameter companion: run iOS tests on another simulator of the same model, so the preview stays open.
    public func tests(companion: Bool = false, onLine: (@Sendable (String) -> Void)? = nil) async throws(ProjectError) -> HostTests {
        // Products of their own: SwiftPM and Xcode lock theirs, and a test run must not hold up a host build.
        var own = self
        own.buildDirectory = buildDirectory.appendingPathComponent("tests")
        let build = try own.prepare(.debug)
        let toolchain = try await Toolchain.current()
        if case .xcode = project.config.host { try toolchain.requireXcode() }
        _ = try refreshSDK(onLine)
        // Known without reading manifests, which takes seconds.
        if !build.isResolved || resolves, let resolved = try await own.download(try await dependencies().remote, for: build, retry: "uilens test --resolve", onLine: onLine) {
            guard resolved.succeeded else { throw ProjectError(DiagnosticParser.plain(resolved.output)) }
        }
        let source: any TestSource, home: URL
        switch project.config.host {
        case .swiftPM(let path, _):
            home = try project.resolve(path)
            var tests = SwiftPMTests(package: home)
            tests.options = own.packageOptions
            source = tests
        case .xcode(let path, let scheme, let platform, _, _):
            let container = try project.resolve(path)
            home = container.deletingLastPathComponent()
            var tests = platform == .macOS ? XcodeTests(macProject: container, scheme: scheme, derivedData: own.derivedData)
                : XcodeTests(project: container, scheme: scheme, simulator: simulator ?? "", derivedData: own.derivedData, companion: companion)
            tests.options = own.xcodeOptions
            source = tests
        }
        let goldens: URL = if let named = project.config.goldens { try project.resolve(named) } else { home.appendingPathComponent("Goldens") }
        return HostTests(source: source, goldens: goldens)
    }
}
#endif
