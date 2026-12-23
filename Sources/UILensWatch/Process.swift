#if os(macOS)
import Foundation

/// Output and exit status of a finished command.
public struct CommandResult: Sendable {
    public var status: Int32
    public var output: String
    /// Wall-clock time from launch to exit.
    public var millis: Int
    public var succeeded: Bool { status == 0 }

    public init(status: Int32, output: String, millis: Int = 0) { (self.status, self.output, self.millis) = (status, output, millis) }
}

/// Runs a command and collects stdout and stderr together, as a developer would see them.
public enum Command {
    /// `onLine` sees each output line as it arrives. Cancelling the calling task terminates the
    /// command (SIGINT, then SIGTERM and SIGKILL) and returns what it printed so far.
    public static func run(_ arguments: [String], in directory: URL? = nil, environment: [String: String]? = nil,
                           onLine: (@Sendable (String) -> Void)? = nil) async -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = arguments
        process.currentDirectoryURL = directory
        if let environment { process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 } }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        // terminationHandler, not waitUntilExit: waitUntilExit spins the current run loop, and a
        // concurrency pool thread has none, so it can wait forever after the child has exited.
        let exited = AsyncStream<Int32> { continuation in
            process.terminationHandler = { finished in
                continuation.yield(finished.terminationStatus)
                continuation.finish()
            }
        }
        let started = ContinuousClock.now
        do {
            try process.run()
        } catch {
            return CommandResult(status: -1, output: "Cannot run \(arguments.joined(separator: " ")): \(error)")
        }
        let child = ChildProcess(process)
        return await withTaskCancellationHandler {
            // Drain the pipe while the child runs: a full pipe buffer would block it forever. Not in a
            // task: the read blocks until the child ends, and a few builds at once would take every
            // thread of the concurrency pool, which has one per core.
            let data = await withCheckedContinuation { continuation in
                DispatchQueue(label: "uilens.command.output").async { continuation.resume(returning: Self.drain(pipe.fileHandleForReading, onLine: onLine)) }
            }
            var status: Int32 = -1
            for await code in exited { status = code }
            let elapsed = started.duration(to: .now)
            let millis = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
            return CommandResult(status: status, output: String(decoding: data, as: UTF8.self), millis: millis)
        } onCancel: {
            child.stop()
        }
    }

    private static func drain(_ handle: FileHandle, onLine: (@Sendable (String) -> Void)?) -> Data {
        guard let onLine else { return handle.readDataToEndOfFile() }
        var all = Data(), pending = Data()
        while true {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            all.append(chunk)
            pending.append(chunk)
            while let newline = pending.firstIndex(of: 10) {
                onLine(String(decoding: pending[pending.startIndex..<newline], as: UTF8.self))
                pending.removeSubrange(pending.startIndex...newline)
            }
        }
        if !pending.isEmpty { onLine(String(decoding: pending, as: UTF8.self)) }
        return all
    }
}

/// A running child that a cancellation handler on another thread may stop.
private final class ChildProcess: @unchecked Sendable {
    // Process is thread-safe for terminate and isRunning; it is just not marked Sendable.
    private let process: Process
    init(_ process: Process) { self.process = process }

    /// SIGINT first: swift test and xcodebuild stop their own children on it, as on Ctrl-C.
    func stop() {
        guard process.isRunning else { return }
        process.interrupt()
        let pid = process.processIdentifier
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [process] in
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 4) { [process] in
            if process.isRunning { kill(pid, SIGKILL) }
        }
    }
}
#endif
