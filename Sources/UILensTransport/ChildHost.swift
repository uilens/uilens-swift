#if os(macOS)
import Foundation
import UILensProtocol

/// The last bytes a process printed.
final class OutputTail: @unchecked Sendable {
    static let limit = 64 * 1024
    private let lock = NSLock()
    private var data = Data()

    func append(_ more: Data) {
        lock.withLock {
            data.append(more)
            if data.count > Self.limit { data = Data(data.suffix(Self.limit)) }
        }
    }
    /// The last lines, for a message.
    func lines(_ count: Int = 6) -> String {
        String(decoding: lock.withLock { data }, as: UTF8.self).split(separator: "\n").suffix(count).joined(separator: "\n")
    }
}

/// A preview host started as a child process, or in a simulator through `simctl`, which then is the
/// child and stays attached to the app.
final class ChildHost: ChannelPeer, @unchecked Sendable {
    private let process: Process
    private let output = OutputTail()
    private let exited: AsyncStream<Never>
    /// Ends the app in the simulator; the child is only `simctl`.
    private let terminateApp: [String]?
    private let lock = NSLock()
    private var stopping: Task<Void, Never>?

    static func start(_ artifact: HostArtifact, variables: [String: String]) async throws(WireFailure) -> ChildHost {
        switch artifact {
        case .executable(let url):
            return try ChildHost(url, arguments: [], variables: variables)
        case .macApp(let url):
            guard let executable = Bundle(url: url)?.executableURL else { throw WireFailure(.internalError, "\(url.path) is not an application") }
            return try ChildHost(executable, arguments: [], variables: variables)
        case .simulatorApp(let url, let bundleId, let device):
            // Refused here because simctl would read them as options.
            guard !bundleId.hasPrefix("-"), !device.hasPrefix("-") else { throw WireFailure(.internalError, "\"\(bundleId)\" on \"\(device)\" is not an app on a simulator") }
            // Copying a large app to a busy simulator takes a while.
            let install = try await finish(["simctl", "install", device, url.path], within: .seconds(120))
            guard install.status == 0 else { throw WireFailure(.internalError, "Cannot install the preview host on the simulator: \(install.story)\nIf the simulator is off, start it (xcrun simctl boot \(device)) and build again.") }
            // simctl hands variables with this prefix to the app, without it.
            let forwarded = Dictionary(uniqueKeysWithValues: variables.map { ("SIMCTL_CHILD_\($0.key)", $0.value) })
            return try ChildHost(simctl, arguments: ["simctl", "launch", "--console", "--terminate-running-process", device, bundleId],
                                 variables: forwarded, terminateApp: ["simctl", "terminate", device, bundleId])
        }
    }

    private static let simctl = URL(fileURLWithPath: "/usr/bin/xcrun")

    /// Runs a command that ends by itself, and stops it when it does not or when the task is cancelled.
    static func finish(_ arguments: [String], of tool: URL = simctl, within limit: Duration) async throws(WireFailure) -> (status: Int32, story: String) {
        let child = try ChildHost(tool, arguments: arguments, variables: [:]), deadline = ContinuousClock.now + limit
        let late = Task { try await Task.sleep(until: deadline); await child.stop() }
        defer { late.cancel() }
        let story = await child.ended()
        // Asking a running process for its exit status raises an exception that Swift cannot catch.
        guard !child.process.isRunning else {
            await child.stop()
            throw WireFailure(.cancelled, "\(arguments.prefix(2).joined(separator: " ")) was cancelled")
        }
        guard .now < deadline else { throw WireFailure(.timedOut, "\(arguments.prefix(2).joined(separator: " ")) did not end within \(limit.components.seconds) s") }
        return (child.process.terminationStatus, story)
    }

    private init(_ executable: URL, arguments: [String], variables: [String: String], terminateApp: [String]? = nil) throws(WireFailure) {
        self.terminateApp = terminateApp
        process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(variables) { $1 }
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [output] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil } else { output.append(data) }
        }
        let (exited, markExited) = AsyncStream.makeStream(of: Never.self)
        self.exited = exited
        process.terminationHandler = { _ in markExited.finish() }
        do { try process.run() } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            throw WireFailure(.internalError, "Cannot start \(executable.path): \(error.localizedDescription)")
        }
    }

    var lastOutput: String {
        let lines = output.lines()
        return lines.isEmpty ? "It printed nothing." : "It printed last:\n\(lines)"
    }

    /// Waits for the end of the process, or of the calling task, and says how it ended.
    func ended() async -> String {
        for await _ in exited {}
        guard !process.isRunning else { return "" }
        // The pipe may hold the reason still.
        try? await Task.sleep(for: .milliseconds(50))
        let how = switch (process.terminationReason, process.terminationStatus) {
        case (.uncaughtSignal, let signal): "it crashed with signal \(signal) (\(String(cString: strsignal(signal))))"
        case (_, 0): "it quit"
        case (_, let status): "it quit with status \(status)"
        }
        return "\(how). \(lastOutput)"
    }

    func postMortem() async -> String? {
        for _ in 0..<40 where process.isRunning { try? await Task.sleep(for: .milliseconds(50)) }
        return process.isRunning ? nil : await ended()
    }

    func stop() async {
        await lock.withLock {
            let task = stopping ?? Task { await terminate() }
            stopping = task
            return task
        }.value
    }

    /// A host quits by itself when its connection ends, so it gets a moment before it is told to,
    /// and another before it is killed.
    private func terminate() async {
        if await quits(within: .milliseconds(500)) { return }
        if let terminateApp { _ = try? await Self.finish(terminateApp, within: .seconds(10)) }
        process.terminate()
        if await quits(within: .seconds(2)) { return }
        kill(process.processIdentifier, SIGKILL)
        _ = await quits(within: .seconds(2))
    }

    private func quits(within limit: Duration) async -> Bool {
        let deadline = ContinuousClock.now + limit
        while process.isRunning, .now < deadline { try? await Task.sleep(for: .milliseconds(25)) }
        return !process.isRunning
    }
}
#endif
