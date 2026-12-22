#if os(macOS)
import Foundation
import UILensProtocol

/// Starts a preview host and waits until it has joined.
public struct HostLauncher: Sendable {
    /// What this desktop can use; the host answers with what it can do.
    static let supported: [Capability] = [.liveArgs, .actions, .capture, .previewWindow, .profiling]

    /// Recorded by the host with every measurement.
    public var toolchain: String?
    public var commit: String?
    public init(toolchain: String? = nil, commit: String? = nil) { (self.toolchain, self.commit) = (toolchain, commit) }

    /// Launches `artifact` with a fresh socket and token. The host is stopped if it does not join in
    /// time, and when the channel closes.
    public func launch(_ artifact: HostArtifact, timeout: Duration = .seconds(20)) async throws(WireFailure) -> any HostChannel {
        let door = try HostDoor(token: Self.makeToken())
        defer { door.close() }
        var variables = [HostVariables.socket: door.path, HostVariables.token: door.token]
        variables[HostVariables.toolchain] = toolchain
        variables[HostVariables.commit] = commit
        let host = try await ChildHost.start(artifact, variables: variables)
        do throws(WireFailure) {
            let (connection, hello, welcome) = try await door.firstHost(within: timeout, orUntil: host)
            return SocketChannel(connection: connection, hello: hello, welcome: welcome, peer: host)
        } catch {
            await host.stop()
            throw error
        }
    }

    /// 256 random bits from the system generator.
    private static func makeToken() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<4).map { _ in String(format: "%016llx", generator.next() as UInt64) }.joined()
    }
}

/// The listening socket one host knocks on. It exists only until that host has joined.
final class HostDoor: @unchecked Sendable {
    /// Connections that have not proved themselves yet; more of them are turned away unread.
    static let maxPending = 8

    let token: String
    let path: String
    private let directory: String
    private let source: any DispatchSourceRead
    private let queue = DispatchQueue(label: "uilens.door")
    private let arrivals: AsyncStream<Result<Arrival, WireFailure>>
    private let arrive: AsyncStream<Result<Arrival, WireFailure>>.Continuation
    private let lock = NSLock()
    private var pending = 0
    private var closed = false

    struct Arrival: Sendable { let connection: Connection, hello: Hello, welcome: Welcome }

    init(token: String) throws(WireFailure) {
        self.token = token
        directory = try Self.makeDirectory()
        path = directory + "/s"
        let fd: Int32
        do throws(WireFailure) { fd = try UnixSocket.listen(at: path) } catch {
            try? FileManager.default.removeItem(atPath: directory)
            throw error
        }
        (arrivals, arrive) = AsyncStream.makeStream()
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.admit(accept(fd, nil, nil)) }
        source.setCancelHandler { Darwin.close(fd) }
        source.resume()
    }

    /// `mkdtemp` makes a directory only this user can enter, inside the per-user temporary directory
    /// the system reports. `TMPDIR` is not asked: it may be long, shared or someone else's choice.
    private static func makeDirectory() throws(WireFailure) -> String {
        var base = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard confstr(_CS_DARWIN_USER_TEMP_DIR, &base, base.count) > 0 else { throw UnixSocket.failure("There is no temporary directory for this user") }
        let root = String(decoding: base.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
        var template = Array((root + "uilens-XXXXXX").utf8CString)
        guard mkdtemp(&template) != nil else { throw UnixSocket.failure("Cannot create a directory for the socket") }
        return String(decoding: template.dropLast().map(UInt8.init(bitPattern:)), as: UTF8.self)
    }

    private func admit(_ fd: Int32) {
        guard fd >= 0 else { return }
        guard lock.withLock({ if closed || pending >= Self.maxPending { return false }; pending += 1; return true }) else { Darwin.close(fd); return }
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            defer { lock.withLock { pending -= 1 } }
            // An accepted socket inherits the listener's non-blocking mode.
            _ = fcntl(fd, F_SETFL, 0)
            do throws(WireFailure) {
                let (connection, hello, welcome) = try acceptHost(fd, token: token, supported: HostLauncher.supported, timeout: .seconds(5))
                arrive.yield(.success(Arrival(connection: connection, hello: hello, welcome: welcome)))
            } catch { arrive.yield(.failure(error)) }
        }
    }

    /// The first process that proves it was started for this door. A stranger is turned away and
    /// does not keep the real host out; a host of another protocol ends the wait, because no other
    /// one will come.
    func firstHost(within timeout: Duration, orUntil host: ChildHost? = nil) async throws(WireFailure) -> (Connection, Hello, Welcome) {
        enum Step: Sendable { case knock(Result<Arrival, WireFailure>), exited(String), late }
        let (steps, step) = AsyncStream.makeStream(of: Step.self)
        let watchers = [
            Task { [arrivals] in for await arrival in arrivals { step.yield(.knock(arrival)) } },
            Task { if let story = await host?.ended(), !Task.isCancelled { step.yield(.exited(story)) } },
            Task { if (try? await Task.sleep(for: timeout)) != nil { step.yield(.late) } },
        ]
        defer { watchers.forEach { $0.cancel() } }
        var refused: WireFailure?
        for await next in steps {
            switch next {
            case .knock(.success(let arrival)): return (arrival.connection, arrival.hello, arrival.welcome)
            case .knock(.failure(let failure)):
                refused = failure
                if failure.code == .incompatibleVersion { throw failure }
            case .exited(let story):
                throw refused ?? WireFailure(.disconnected, "The preview host stopped before it connected: \(story)")
            case .late:
                throw refused ?? WireFailure(.timedOut, "The preview host did not connect within \(timeout.milliseconds) ms. " + (host?.lastOutput ?? ""))
            }
        }
        throw WireFailure(.cancelled, "The launch was cancelled")
    }

    func close() {
        lock.withLock { closed = true }
        source.cancel()
        arrive.finish()
        try? FileManager.default.removeItem(atPath: directory)
    }
}
#endif
