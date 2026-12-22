import Foundation
import UILensProtocol

/// A framed, full-duplex connection over one socket, the same for both sides. Reading and writing
/// happen on their own queues; what waits to be written is bounded, so a peer that stops reading
/// costs a connection and not this process's memory.
final class Connection: @unchecked Sendable {
    /// Room for one frame of the largest size and a few small ones behind it.
    static let maxPending = WireFormat.maxFrame + 1024 * 1024
    /// Above this, messages nobody waits for are dropped instead of queued.
    static let droppableAbove = 1024 * 1024

    private let fd: Int32
    private let reading = DispatchQueue(label: "uilens.connection.read")
    private let writing = DispatchQueue(label: "uilens.connection.write")
    private let lock = NSLock()
    private var pending = 0
    private var nextId: UInt64 = 1
    private var reason: WireFailure?
    private var descriptorOpen = true

    init(_ fd: Int32) { self.fd = fd }

    /// Only a connection that was never started still owns its descriptor here.
    deinit { if descriptorOpen { close(fd) } }

    /// `onFrame` runs on the reading queue, one frame at a time; `onEnd` runs once, after the last
    /// frame, with the first reason there was to end.
    func start(onFrame: @escaping @Sendable (Envelope, _ bytes: Int) -> Void, onEnd: @escaping @Sendable (WireFailure) -> Void) {
        reading.async { [self] in
            var reader = FrameReader()
            do throws(WireFailure) {
                while let data = try UnixSocket.read(fd, upTo: 64 * 1024) {
                    reader.append(data)
                    while let body = try reader.next() { onFrame(try WireFormat.decode(body), body.count) }
                }
                end(WireFailure(.disconnected, "The connection was closed"))
            } catch {
                end(error)
            }
            // Behind every write that was already queued, so none of them can hit a reused number.
            writing.async { [self] in lock.withLock { descriptorOpen = false; close(fd) } }
            onEnd(lock.withLock { reason! })
        }
    }

    func makeId() -> UInt64 { lock.withLock { defer { nextId += 1 }; return nextId } }

    /// Queues a message. A droppable one is silently left out while the peer is behind.
    func send(_ message: Message, id: UInt64? = nil, replyTo: UInt64? = nil, droppable: Bool = false) throws(WireFailure) {
        let frame = try WireFormat.encode(Envelope(id: id ?? makeId(), replyTo: replyTo, message: message))
        let refused: WireFailure? = lock.withLock {
            if let reason { return reason }
            if droppable, pending > Self.droppableAbove { return nil }
            guard pending + frame.count <= Self.maxPending else { return WireFailure(.disconnected, "The other side stopped reading") }
            pending += frame.count
            writing.async { [self] in
                defer { lock.withLock { pending -= frame.count } }
                guard lock.withLock({ reason == nil }) else { return }
                do throws(WireFailure) { try UnixSocket.write(fd, frame) } catch { end(error) }
            }
            return nil
        }
        if let refused {
            end(refused)
            throw refused
        }
    }

    /// Ends the connection from this side; the reader notices and reports `reason`.
    func end(_ reason: WireFailure) {
        lock.withLock {
            guard self.reason == nil else { return }
            self.reason = reason
            if descriptorOpen { shutdown(fd, SHUT_RDWR) }
        }
    }

    /// Ends the connection once everything queued so far is written.
    func endAfterWriting(_ reason: WireFailure) { writing.async { [self] in end(reason) } }
}
