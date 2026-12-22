#if os(macOS)
import Foundation

/// Builds the preview host. `build()` never throws: a failed build is an ordinary result.
public protocol HostBuilder: Sendable {
    var summary: String { get }
    func build() async -> CommandResult
}

/// `swift build` of one product of a package (the macOS catalog executable).
public struct SwiftPMBuilder: HostBuilder {
    public let package: URL
    public let product: String

    public init(package: URL, product: String) { (self.package, self.product) = (package, product) }

    public var summary: String { "swift build --product \(product) (\(package.lastPathComponent))" }

    public func build() async -> CommandResult {
        await Command.run(["swift", "build", "--package-path", package.path, "--product", product])
    }

    public func executable() async throws -> URL {
        let result = await Command.run(["swift", "build", "--package-path", package.path, "--show-bin-path"])
        guard result.succeeded, let line = result.output.split(separator: "\n").last else { throw WatchError("Cannot find the build directory of \(package.path)") }
        return URL(fileURLWithPath: String(line)).appendingPathComponent(product)
    }
}

/// `xcodebuild build` of an app scheme for one simulator.
public struct XcodeBuilder: HostBuilder {
    public let project: URL
    public let scheme: String
    public let simulator: String
    public let derivedData: URL

    public init(project: URL, scheme: String, simulator: String, derivedData: URL) {
        (self.project, self.scheme, self.simulator, self.derivedData) = (project, scheme, simulator, derivedData)
    }

    public var summary: String { "xcodebuild -scheme \(scheme) (\(project.lastPathComponent))" }

    public func build() async -> CommandResult {
        await Command.run(["xcodebuild", "-project", project.path, "-scheme", scheme, "-destination", "platform=iOS Simulator,id=\(simulator)",
                           "-derivedDataPath", derivedData.path, "build"])
    }

    /// The built app; xcodebuild names it after the target, which xcodegen sets to the scheme name.
    public func app(named name: String? = nil) -> URL {
        derivedData.appendingPathComponent("Build/Products/Debug-iphonesimulator/\(name ?? scheme).app")
    }
}

public struct WatchError: Error, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}
#endif

#if os(macOS)
/// One build at a time across the watcher and test runs: two `xcodebuild`s on one DerivedData
/// fight over its build database.
public actor BuildGate {
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    public init() {}

    public func run<T: Sendable>(_ work: @Sendable () async -> T) async -> T {
        if busy {
            await withCheckedContinuation { waiting.append($0) }
        }
        busy = true
        defer {
            if waiting.isEmpty { busy = false } else { waiting.removeFirst().resume() }
        }
        return await work()
    }
}

/// A builder whose builds wait for the gate.
public struct GatedBuilder<Inner: HostBuilder>: HostBuilder {
    public let inner: Inner
    public let gate: BuildGate
    public init(_ inner: Inner, gate: BuildGate) { (self.inner, self.gate) = (inner, gate) }
    public var summary: String { inner.summary }
    public func build() async -> CommandResult { await gate.run { await inner.build() } }
}
#endif
