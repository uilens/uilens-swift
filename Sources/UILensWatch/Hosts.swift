#if os(macOS)
import Foundation
import UILensCore

/// A running preview host that can be relaunched with new code.
public protocol PreviewHost: Sendable {
    /// Where the host keeps `manager.json` and reads `status.json` and `control.json`. It may
    /// change across relaunches (a simulator reinstall moves the app's data container).
    func stateDirectory() async throws -> URL
    /// Stops the running instance, if any, and starts the freshly built one. Returns its pid.
    func relaunch(reloadStartedAt: Date?) async throws -> Int32?
    func stop() async
}

extension Date {
    /// The format of `--reload-started`: whole milliseconds since 1970, comparable across processes.
    public var epochMillis: Int64 { Int64((timeIntervalSince1970 * 1000).rounded()) }
}

/// The macOS catalog executable run as a child process.
public actor MacProcessHost: PreviewHost {
    let executable: @Sendable () async throws -> URL
    let directory: URL
    let extraArguments: [String]
    private var process: Process?

    public init(executable: @escaping @Sendable () async throws -> URL, stateDirectory: URL, extraArguments: [String] = []) {
        (self.executable, self.directory, self.extraArguments) = (executable, stateDirectory, extraArguments)
    }

    public func stateDirectory() -> URL { directory }

    public func relaunch(reloadStartedAt: Date?) async throws -> Int32? {
        await stop()
        let process = Process()
        process.executableURL = try await executable()
        var arguments = ["--state-dir", directory.path] + extraArguments
        if let reloadStartedAt { arguments += ["--reload-started", String(reloadStartedAt.epochMillis)] }
        process.arguments = arguments
        try process.run()
        self.process = process
        return process.processIdentifier
    }

    /// SIGTERM lets the host flush its state file; a host that hangs is killed after two seconds.
    public func stop() async {
        guard let process, process.isRunning else { self.process = nil; return }
        process.terminate()
        for _ in 0..<40 where process.isRunning { try? await Task.sleep(for: .milliseconds(50)) }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        self.process = nil
    }
}

/// The iOS catalog app on a simulator: `simctl install`, then `simctl launch`.
public struct SimulatorHost: PreviewHost {
    public let device: String
    public let bundleID: String
    public let app: URL
    /// The catalog title passed to `MobileCatalogScene`; it names the state folder in the container.
    public let title: String
    public let extraArguments: [String]

    public init(device: String, bundleID: String, app: URL, title: String, extraArguments: [String] = []) {
        (self.device, self.bundleID, self.app, self.title, self.extraArguments) = (device, bundleID, app, title, extraArguments)
    }

    public func stateDirectory() async throws -> URL {
        let result = await Command.run(["xcrun", "simctl", "get_app_container", device, bundleID, "data"])
        guard result.succeeded, let path = result.output.split(separator: "\n").last else {
            throw WatchError("The app \(bundleID) is not installed on \(device) yet")
        }
        return URL(fileURLWithPath: String(path)).appendingPathComponent("Library/Application Support/UILens/\(title)")
    }

    public func relaunch(reloadStartedAt: Date?) async throws -> Int32? {
        let install = await Command.run(["xcrun", "simctl", "install", device, app.path])
        guard install.succeeded else { throw WatchError("simctl install failed: \(install.output)") }
        var arguments = ["xcrun", "simctl", "launch", "--terminate-running-process", device, bundleID] + extraArguments
        if let reloadStartedAt { arguments += ["--reload-started", String(reloadStartedAt.epochMillis)] }
        let launch = await Command.run(arguments)
        guard launch.succeeded else { throw WatchError("simctl launch failed: \(launch.output)") }
        // simctl prints "<bundle id>: <pid>".
        return launch.output.split(separator: ":").last.flatMap { Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    public func stop() async {
        _ = await Command.run(["xcrun", "simctl", "terminate", device, bundleID])
    }
}
#endif
