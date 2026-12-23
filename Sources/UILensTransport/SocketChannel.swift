import Foundation
import UILensProtocol

/// The process behind a channel, as far as the channel cares.
protocol ChannelPeer: Sendable {
    /// How the process ended and what it printed last; nil when it still runs after a short wait.
    func postMortem() async -> String?
    /// Stops the process and removes what was made for it. Safe to call twice.
    func stop() async
}

/// The desktop's end of an accepted connection.
public final class SocketChannel: HostChannel, @unchecked Sendable {
    /// An event is a status line or a callback. Only the catalog may be larger.
    static let maxEvent = 256 * 1024
    static let maxWaitingEvents = 1024
    /// A failure is shown to a person as it is.
    static let maxFailure = 4096

    public let hello: Hello
    public let welcome: Welcome
    public let events: AsyncStream<Message>

    private struct Waiting {
        /// A request takes whatever comes first as its answer; an exchange goes on until the last part.
        let single: Bool
        let deliver: @Sendable (Result<Message, WireFailure>) -> Void
    }

    private let connection: Connection
    private let peer: (any ChannelPeer)?
    private let yieldEvent: AsyncStream<Message>.Continuation
    private let lock = NSLock()
    private var waiting: [UInt64: Waiting] = [:]
    private var ended: WireFailure?
    private var closing: Task<Void, Never>?
    private var hasCatalog = false
    private let gone: AsyncStream<Never>
    private let markGone: AsyncStream<Never>.Continuation

    init(connection: Connection, hello: Hello, welcome: Welcome, peer: (any ChannelPeer)? = nil) {
        (self.connection, self.hello, self.welcome, self.peer) = (connection, hello, welcome, peer)
        // The oldest are kept: the catalog comes first, and a flood after it must not push it out.
        (events, yieldEvent) = AsyncStream.makeStream(bufferingPolicy: .bufferingOldest(Self.maxWaitingEvents))
        (gone, markGone) = AsyncStream.makeStream()
        connection.start(onFrame: { [weak self] in self?.receive($0, bytes: $1) }, onEnd: { [self] reason in
            // The process usually ends right behind its socket, and knows better what happened.
            Task {
                var reason = reason
                if reason.code == .disconnected, !isClosing, let story = await peer?.postMortem() { reason.message = "\(hello.process.title) stopped: \(story)" }
                finish(reason)
                await peer?.stop()
            }
        })
    }

    // MARK: Receiving

    private func receive(_ envelope: Envelope, bytes: Int) {
        if let id = envelope.replyTo {
            let found: Waiting? = lock.withLock {
                guard let entry = waiting[id] else { return nil }
                if entry.single || envelope.message.endsExchange { waiting[id] = nil }
                return entry
            }
            // An answer nobody waits for any more belongs to a request that was cancelled or timed out.
            switch envelope.message {
            case .failure(let failure): found?.deliver(.failure(WireFailure(failure.code, String(failure.message.prefix(Self.maxFailure)))))
            case .unknown(let type): found?.deliver(.failure(WireFailure(.unsupported, "The host answered with \"\(type)\", which this desktop does not know")))
            default: found?.deliver(.success(envelope.message))
            }
            return
        }
        switch envelope.message {
        case .catalog:
            guard lock.withLock({ defer { hasCatalog = true }; return !hasCatalog }) else {
                connection.end(WireFailure(.malformed, "The host sent a second catalog"))
                return
            }
            yieldEvent.yield(envelope.message)
        case .failure, .storyStatus, .action, .log:
            guard bytes <= Self.maxEvent else {
                connection.end(WireFailure(.malformed, "The host sent a \(envelope.message.type) of \(bytes) bytes; \(Self.maxEvent) are allowed"))
                return
            }
            yieldEvent.yield(envelope.message)
        case .ping:
            try? connection.send(.ok, replyTo: envelope.id, droppable: true)
        default:
            try? connection.send(.failure(WireFailure(.unsupported, "A host may not send \"\(envelope.message.type)\"")), replyTo: envelope.id, droppable: true)
        }
    }

    private func finish(_ reason: WireFailure) {
        let all = lock.withLock {
            ended = reason
            defer { waiting = [:] }
            return waiting.values
        }
        for entry in all { entry.deliver(.failure(reason)) }
        yieldEvent.finish()
        markGone.finish()
    }

    // MARK: Asking

    private func refusal(of message: Message) -> WireFailure? {
        guard let needed = message.needs, !welcome.capabilities.contains(needed) else { return nil }
        return WireFailure(.unsupported, "\(hello.process.title) was built with UILens \(hello.sdkVersion), which does not offer \"\(needed)\"")
    }

    /// Registers before sending, so an answer cannot arrive first.
    private func ask(_ message: Message, id: UInt64, timeout: Duration, entry: Waiting) {
        let refused = refusal(of: message) ?? lock.withLock {
            if ended == nil { waiting[id] = entry }
            return ended
        }
        if let refused { entry.deliver(.failure(refused)); return }
        do throws(WireFailure) { try connection.send(message, id: id) } catch {
            // When the connection ended, `finish` tells every waiter, with the better reason.
            if error.code != .disconnected { lock.withLock { waiting.removeValue(forKey: id) }?.deliver(.failure(error)) }
            return
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(timeout.milliseconds)) { [weak self] in
            self?.abandon(id, WireFailure(.timedOut, "\(self?.hello.process.title ?? "The host") did not answer \"\(message.type)\" within \(timeout.milliseconds) ms"))
        }
    }

    /// Stops waiting and tells the host to stop working.
    private func abandon(_ id: UInt64, _ failure: WireFailure) {
        guard let entry = lock.withLock({ waiting.removeValue(forKey: id) }) else { return }
        try? connection.send(.cancel(id), droppable: true)
        entry.deliver(.failure(failure))
    }

    public func request(_ message: Message, timeout: Duration) async throws(WireFailure) -> Message {
        let id = connection.makeId()
        let result: Result<Message, WireFailure> = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                ask(message, id: id, timeout: timeout, entry: Waiting(single: true) { continuation.resume(returning: $0) })
                // The handler below may have run before there was anything to abandon.
                if Task.isCancelled { abandon(id, Self.cancelled) }
            }
        } onCancel: { abandon(id, Self.cancelled) }
        return try result.get()
    }

    private static let cancelled = WireFailure(.cancelled, "The request was cancelled")

    /// A run that says how long it may take gets that and some time to report.
    private static func limit(of message: Message) -> Duration {
        guard case .profile(let request) = message else { return .seconds(30) }
        return .milliseconds(min(max(request.timeoutMillis, 0), 86_400_000)) + .seconds(15)
    }

    public func exchange(_ message: Message) -> AsyncThrowingStream<Message, any Error> {
        let id = connection.makeId()
        // Progress may be skipped, the last part may not: the newest are kept.
        return AsyncThrowingStream(bufferingPolicy: .bufferingNewest(64)) { continuation in
            continuation.onTermination = { [weak self] end in
                if case .cancelled = end { self?.abandon(id, Self.cancelled) }
            }
            ask(message, id: id, timeout: Self.limit(of: message), entry: Waiting(single: false) { result in
                switch result {
                case .success(let answer):
                    continuation.yield(answer)
                    if answer.endsExchange { continuation.finish() }
                case .failure(let failure): continuation.finish(throwing: failure)
                }
            })
        }
    }

    /// The entries stay, so each stream still gets the answer that ends it.
    public func cancelExchanges() async {
        for id in lock.withLock({ waiting.filter { !$0.value.single }.keys }) { try? connection.send(.cancel(id)) }
    }

    // MARK: Closing

    public func close() async {
        await lock.withLock {
            let task = closing ?? Task { await shutDown() }
            closing = task
            return task
        }.value
    }

    private var isClosing: Bool { lock.withLock { closing != nil } }

    private func shutDown() async {
        let reason = WireFailure(.disconnected, "The connection to \(hello.process.title) was closed")
        try? connection.send(.shutdown)
        connection.endAfterWriting(reason)
        // A host that no longer reads would hold that write forever.
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [connection] in connection.end(reason) }
        for await _ in gone {}
        await peer?.stop()
    }
}

/// The desktop's half of the handshake on a fresh socket. Closes `fd` when it refuses.
func acceptHost(_ fd: Int32, token: String, supported: [Capability], timeout: Duration) throws(WireFailure) -> (Connection, Hello, Welcome) {
    /// Enough for any hello; far too little to matter when a stranger sends it.
    let maxHello = 64 * 1024
    do throws(WireFailure) {
        UnixSocket.prepare(fd)
        try UnixSocket.requireSameUser(fd)
        let envelope = try UnixSocket.readFrame(fd, limit: maxHello, before: .now + timeout)
        guard case .hello(let hello) = envelope.message else { throw WireFailure(.malformed, "The first message must be hello, not \"\(envelope.message.type)\"") }
        let welcome = try Negotiation.answer(hello, token: token, supported: supported).get()
        try UnixSocket.write(fd, try WireFormat.encode(Envelope(id: 0, replyTo: envelope.id, message: .welcome(welcome))))
        return (Connection(fd), hello, welcome)
    } catch {
        // The host prints it and quits; a peer that is already gone does not need to know.
        if let frame = try? WireFormat.encode(Envelope(id: 0, message: .failure(error))) { try? UnixSocket.write(fd, frame) }
        Darwin.close(fd)
        throw error
    }
}
