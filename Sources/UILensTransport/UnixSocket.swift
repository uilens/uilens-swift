import Foundation
import UILensProtocol

/// The few POSIX calls behind a connection. Everything here blocks, so callers run it off the main
/// thread.
enum UnixSocket {
    /// `sun_path` holds 104 bytes with its terminator.
    static let maxPath = 103

    static func failure(_ what: String, _ code: Int32 = errno) -> WireFailure {
        WireFailure(.internalError, "\(what): \(String(cString: strerror(code)))")
    }

    private static func withAddress<T>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) throws(WireFailure) -> T {
        let bytes = Array(path.utf8)
        guard bytes.count <= maxPath else { throw WireFailure(.internalError, "The socket path is \(bytes.count) bytes long; macOS allows \(maxPath): \(path)") }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    private static func make() throws(WireFailure) -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw failure("Cannot create a socket") }
        prepare(fd)
        return fd
    }

    /// A peer that vanishes must give EPIPE, not kill this process with SIGPIPE; and a child
    /// process must not inherit the connection and keep it open.
    static func prepare(_ fd: Int32) {
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
    }

    static func listen(at path: String) throws(WireFailure) -> Int32 {
        let fd = try make()
        let bound: Int32
        do { bound = try withAddress(path) { bind(fd, $0, $1) } } catch { Darwin.close(fd); throw error }
        guard bound == 0, Darwin.listen(fd, 8) == 0 else {
            let error = failure("Cannot listen at \(path)")
            Darwin.close(fd)
            throw error
        }
        // The accept source may be told about a peer that has already gone.
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        return fd
    }

    static func connect(to path: String) throws(WireFailure) -> Int32 {
        let fd = try make()
        let connected: Int32
        do { connected = try withAddress(path) { Darwin.connect(fd, $0, $1) } } catch { Darwin.close(fd); throw error }
        guard connected == 0 else {
            let error = failure("Cannot reach UILens Desktop at \(path)")
            Darwin.close(fd)
            throw error
        }
        return fd
    }

    /// Asks the kernel, not the peer, who opened the other end.
    static func requireSameUser(_ fd: Int32) throws(WireFailure) {
        var uid = uid_t.max, gid = gid_t.max
        guard getpeereid(fd, &uid, &gid) == 0 else { throw WireFailure(.unauthorized, "The kernel does not say who opened the connection") }
        guard uid == getuid() else { throw WireFailure(.unauthorized, "The connection belongs to another user (uid \(uid))") }
    }

    /// Nil at the end of the stream.
    static func read(_ fd: Int32, upTo count: Int) throws(WireFailure) -> Data? {
        var buffer = [UInt8](repeating: 0, count: count)
        while true {
            let n = Darwin.read(fd, &buffer, count)
            if n > 0 { return Data(buffer[0..<n]) }
            if n == 0 { return nil }
            if errno != EINTR { throw WireFailure(.disconnected, "The connection broke: \(String(cString: strerror(errno)))") }
        }
    }

    static func write(_ fd: Int32, _ data: Data) throws(WireFailure) {
        var rest = data[...]
        while !rest.isEmpty {
            let n = rest.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
            if n >= 0 { rest = rest.dropFirst(n); continue }
            if errno != EINTR { throw WireFailure(.disconnected, "The connection broke: \(String(cString: strerror(errno)))") }
        }
    }

    /// One frame of the handshake. It never reads past the frame, so nothing of what follows is
    /// lost, and it takes no more than `limit` from a peer that has not proved who it is.
    static func readFrame(_ fd: Int32, limit: Int, before deadline: ContinuousClock.Instant) throws(WireFailure) -> Envelope {
        var reader = FrameReader(limit: limit)
        var header = Data(), missing = 4
        while true {
            let left = ContinuousClock.now.duration(to: deadline)
            var poller = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&poller, 1, Int32(clamping: max(left.milliseconds, 0)))
            if ready < 0, errno == EINTR { continue }
            guard ready > 0 else { throw WireFailure(.timedOut, "The other side did not introduce itself in time") }
            guard let data = try read(fd, upTo: missing) else { throw WireFailure(.disconnected, "The other side closed the connection before the handshake") }
            reader.append(data)
            missing -= data.count
            if header.count < 4 {
                header += data
                // Checked by the reader's `next` below before any of it is read.
                if header.count == 4 { missing = header.reduce(0) { $0 << 8 | Int($1) } }
            }
            if let body = try reader.next() { return try WireFormat.decode(body) }
        }
    }
}

extension Duration {
    var milliseconds: Int {
        let (seconds, attoseconds) = components
        // A day is longer than anything here may wait, and keeps the arithmetic far from overflow.
        return Int(min(max(seconds, -86_400), 86_400)) * 1000 + Int(attoseconds / 1_000_000_000_000_000)
    }
}

/// Runs blocking work on a thread of its own: a blocked thread of Swift's pool would starve every
/// other task.
func blocking<T: Sendable>(_ work: @escaping @Sendable () throws(WireFailure) -> T) async throws(WireFailure) -> T {
    let result: Result<T, WireFailure> = await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
            do throws(WireFailure) { continuation.resume(returning: .success(try work())) } catch { continuation.resume(returning: .failure(error)) }
        }
    }
    return try result.get()
}
