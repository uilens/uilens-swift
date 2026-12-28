import Foundation
import UILensProtocol

/// The host's end of the connection to the desktop that started it.
public final class HostConnection: Sendable {
    public let welcome: Welcome
    /// What the desktop asks, in order. Ends when the desktop is gone; there is one consumer.
    public let requests: AsyncStream<Envelope>
    private let connection: Connection

    /// Whether UILens Desktop started this process.
    public static var isExpected: Bool { ProcessInfo.processInfo.environment[HostVariables.socket] != nil }

    /// Joins the desktop named in this process's environment. The variables are removed: code of
    /// the project, and processes it starts, have no use for the token. `onDisconnect` runs on a
    /// background queue, so it is reached even while a story blocks the main thread.
    public static func join(process: HostProcess, capabilities: [Capability], onDisconnect: @escaping @Sendable () -> Void = {}) async throws(WireFailure) -> HostConnection {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment[HostVariables.socket], let token = environment[HostVariables.token] else {
            throw WireFailure(.unauthorized, "\(HostVariables.socket) and \(HostVariables.token) are not set; open the project in UILens Desktop")
        }
        unsetenv(HostVariables.socket)
        unsetenv(HostVariables.token)
        return try await blocking { () throws(WireFailure) in
            try join(UnixSocket.connect(to: path), hello: Hello(token: token, process: process, capabilities: capabilities), onDisconnect: onDisconnect)
        }
    }

    static func join(_ fd: Int32, hello: Hello, timeout: Duration = .seconds(10), onDisconnect: @escaping @Sendable () -> Void = {}) throws(WireFailure) -> HostConnection {
        do throws(WireFailure) {
            UnixSocket.prepare(fd)
            try UnixSocket.requireSameUser(fd)
            try UnixSocket.write(fd, try WireFormat.encode(Envelope(id: 0, message: .hello(hello))))
            switch try UnixSocket.readFrame(fd, limit: 64 * 1024, before: .now + timeout).message {
            case .welcome(let welcome): return HostConnection(Connection(fd), welcome: welcome, onDisconnect: onDisconnect)
            case .failure(let failure): throw failure
            case let other: throw WireFailure(.malformed, "UILens Desktop answered hello with \"\(other.type)\"")
            }
        } catch {
            Darwin.close(fd)
            throw error
        }
    }

    private init(_ connection: Connection, welcome: Welcome, onDisconnect: @escaping @Sendable () -> Void) {
        (self.connection, self.welcome) = (connection, welcome)
        let (stream, continuation) = AsyncStream.makeStream(of: Envelope.self, bufferingPolicy: .bufferingOldest(1024))
        requests = stream
        connection.start(onFrame: { envelope, _ in
            // Answers end nothing here: a host asks the desktop no questions.
            guard envelope.replyTo == nil else { return }
            if case .dropped = continuation.yield(envelope) {
                try? connection.send(.failure(WireFailure(.busy, "The preview host is behind by 1024 messages")), replyTo: envelope.id, droppable: true)
            }
        }, onEnd: { _ in
            continuation.finish()
            onDisconnect()
        })
    }

    /// Leaves without a word, as a crash would.
    func drop() { connection.end(WireFailure(.disconnected, "dropped")) }

    public func reply(to id: UInt64, _ message: Message) {
        do throws(WireFailure) { try connection.send(message, replyTo: id) } catch {
            // The answer did not fit a frame; the desktop still gets one.
            if error.code == .malformed { try? connection.send(.failure(error), replyTo: id) }
        }
    }

    public func send(_ event: Message) {
        let droppable = switch event { case .action, .log: true; default: false }
        do throws(WireFailure) { try connection.send(event, droppable: droppable) } catch {
            if error.code == .malformed { try? connection.send(.log(error.message), droppable: true) }
        }
    }
}
