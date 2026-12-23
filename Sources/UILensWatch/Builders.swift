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
    /// More `swift build` options, such as a configuration or a scratch directory of its own.
    public var options: [String] = []

    public init(package: URL, product: String) { (self.package, self.product) = (package, product) }

    public var summary: String { "swift build --product \(product) (\(package.lastPathComponent))" }
    public var command: [String] { ["xcrun", "swift", "build", "--package-path", package.path, "--product", product] + options }

    public func build() async -> CommandResult { await build(onLine: nil) }
    public func build(onLine: (@Sendable (String) -> Void)?) async -> CommandResult { await Command.run(command, onLine: onLine) }

    public func executable() async throws -> URL {
        let result = await Command.run(["xcrun", "swift", "build", "--package-path", package.path] + options + ["--show-bin-path"])
        guard result.succeeded, let line = result.output.split(separator: "\n").last else { throw WatchError("Cannot find the build directory of \(package.path)") }
        return URL(fileURLWithPath: String(line)).appendingPathComponent(product)
    }
}

/// Where an Xcode scheme is built and tested.
public enum XcodeDestination: Hashable, Sendable {
    case mac
    case simulator(udid: String)

    public var argument: String {
        switch self {
        case .mac: "platform=macOS"
        case .simulator(let udid): "platform=iOS Simulator,id=\(udid)"
        }
    }
}

/// The `xcodebuild` option that opens a container.
public func xcodeContainerArguments(_ container: URL) -> [String] {
    [container.pathExtension == "xcworkspace" ? "-workspace" : "-project", container.path]
}

/// `xcodebuild build` of an app scheme for one simulator or this Mac.
public struct XcodeBuilder: HostBuilder {
    public let project: URL
    public let scheme: String
    public let destination: XcodeDestination
    public let derivedData: URL
    public var configuration = "Debug"
    /// More `xcodebuild` options.
    public var options: [String] = []

    public init(project: URL, scheme: String, simulator: String, derivedData: URL) {
        self.init(project: project, scheme: scheme, destination: .simulator(udid: simulator), derivedData: derivedData)
    }
    public init(project: URL, scheme: String, destination: XcodeDestination, derivedData: URL) {
        (self.project, self.scheme, self.destination, self.derivedData) = (project, scheme, destination, derivedData)
    }

    public var summary: String { "xcodebuild -scheme \(scheme) (\(project.lastPathComponent))" }

    public var command: [String] {
        ["xcodebuild"] + xcodeContainerArguments(project) + ["-scheme", scheme, "-configuration", configuration, "-destination", destination.argument,
                                                              "-derivedDataPath", derivedData.path] + options + ["build"]
    }

    public func build() async -> CommandResult { await build(onLine: nil) }
    public func build(onLine: (@Sendable (String) -> Void)?) async -> CommandResult { await Command.run(command, onLine: onLine) }

    /// The built app; xcodebuild names it after the target, which xcodegen sets to the scheme name.
    public func app(named name: String? = nil) -> URL {
        let suffix = if case .simulator = destination { "-iphonesimulator" } else { "" }
        return derivedData.appendingPathComponent("Build/Products/\(configuration)\(suffix)/\(name ?? scheme).app")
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
