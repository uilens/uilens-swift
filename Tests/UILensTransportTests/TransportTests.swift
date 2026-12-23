import Foundation
import Testing
import UILensCore
import UILensProtocol
@testable import UILensTransport

private let story = try! StoryId("kit/button--default")
private let everything: [Capability] = [.liveArgs, .actions, .capture, .previewWindow, .profiling]

private func hello(_ token: String, version: ProtocolVersion = .current, capabilities: [Capability] = everything) -> Hello {
    Hello(version: version, token: token, process: .current(title: "Kit"), capabilities: capabilities)
}

/// Both ends of one real connection inside this process.
private struct Pair {
    let channel: SocketChannel
    let host: HostConnection

    init(capabilities: [Capability] = everything, peer: (any ChannelPeer)? = nil, onDisconnect: @escaping @Sendable () -> Void = {}) async throws {
        let door = try HostDoor(token: "secret")
        defer { door.close() }
        async let joined = blocking { () throws(WireFailure) in
            try HostConnection.join(UnixSocket.connect(to: door.path), hello: hello("secret", capabilities: capabilities), onDisconnect: onDisconnect)
        }
        let arrival = try await door.firstHost(within: .seconds(5))
        host = try await joined
        channel = SocketChannel(connection: arrival.0, hello: arrival.1, welcome: arrival.2, peer: peer)
    }
}

/// A connected socket with nothing but bytes on this end.
private struct Raw {
    let channel: SocketChannel
    let fd: Int32

    init() async throws {
        let door = try HostDoor(token: "secret")
        defer { door.close() }
        let fd = try UnixSocket.connect(to: door.path)
        try UnixSocket.write(fd, WireFormat.encode(Envelope(id: 0, message: .hello(hello("secret")))))
        let arrival = try await door.firstHost(within: .seconds(5))
        _ = try UnixSocket.readFrame(fd, limit: 65536, before: .now + .seconds(5))
        self.fd = fd
        channel = SocketChannel(connection: arrival.0, hello: arrival.1, welcome: arrival.2)
    }
    func write(_ data: Data) throws { try UnixSocket.write(fd, data) }
    /// Off the pool: the answer it waits for is written by a task that needs a thread there.
    func read() async throws -> Envelope {
        try await blocking { [fd] () throws(WireFailure) in try UnixSocket.readFrame(fd, limit: WireFormat.maxFrame, before: .now + .seconds(5)) }
    }
}

extension SocketChannel {
    fileprivate func request(_ message: Message) async throws -> Message { try await request(message, timeout: .seconds(10)) }
}

private func failure<T>(_ body: () async throws -> T) async -> WireFailure? {
    do { _ = try await body(); return nil } catch { return error as? WireFailure }
}

@Suite("Joining", .timeLimit(.minutes(1))) struct JoiningTests {
    @Test func theSocketIsPrivateAndGoesAwayWithTheDoor() throws {
        let door = try HostDoor(token: "secret")
        let directory = (door.path as NSString).deletingLastPathComponent
        let attributes = try FileManager.default.attributesOfItem(atPath: directory)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o700)
        #expect((attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid())
        #expect(door.path.utf8.count <= UnixSocket.maxPath)
        door.close()
        #expect(!FileManager.default.fileExists(atPath: directory))
    }

    @Test func aPathThatDoesNotFitIsRefusedNotTruncated() {
        #expect(throws: WireFailure.self) { try UnixSocket.listen(at: "/tmp/" + String(repeating: "x", count: 100)) }
    }

    @Test func aStrangerIsTurnedAwayAndTheHostStillJoins() async throws {
        let door = try HostDoor(token: "secret")
        defer { door.close() }
        let refused = await failure { try await blocking { () throws(WireFailure) in try HostConnection.join(UnixSocket.connect(to: door.path), hello: hello("guess")) } }
        #expect(refused?.code == .unauthorized)
        async let joined = blocking { () throws(WireFailure) in try HostConnection.join(UnixSocket.connect(to: door.path), hello: hello("secret")) }
        _ = try await door.firstHost(within: .seconds(5))
        _ = try await joined
    }

    @Test func aForeignVersionEndsTheLaunchOnBothSides() async throws {
        let door = try HostDoor(token: "secret")
        defer { door.close() }
        async let joined = failure { try await blocking { () throws(WireFailure) in try HostConnection.join(UnixSocket.connect(to: door.path), hello: hello("secret", version: ProtocolVersion(9, 0))) } }
        let seen = await failure { try await door.firstHost(within: .seconds(5)) }
        #expect(seen?.code == .incompatibleVersion)
        #expect(await joined?.code == .incompatibleVersion)
    }

    @Test(arguments: [Data([0, 0, 0, 0]), Data([0x7f, 0, 0, 0, 1]), Data([0, 0, 0, 2]) + Data("{}".utf8)])
    func garbageBeforeTheHandshakeAdmitsNobody(bytes: Data) async throws {
        let door = try HostDoor(token: "secret")
        defer { door.close() }
        let fd = try UnixSocket.connect(to: door.path)
        defer { close(fd) }
        try UnixSocket.write(fd, bytes)
        #expect(await failure { try await door.firstHost(within: .seconds(1)) }?.code == .malformed)
    }

    @Test func nobodyComing() async throws {
        let door = try HostDoor(token: "secret")
        defer { door.close() }
        #expect(await failure { try await door.firstHost(within: .milliseconds(100)) }?.code == .timedOut)
    }
}

@Suite("Channel", .timeLimit(.minutes(1))) struct ChannelTests {
    @Test func answersFindTheirRequestInAnyOrder() async throws {
        let pair = try await Pair()
        Task {
            var held: [Envelope] = []
            for await request in pair.host.requests {
                held.append(request)
                if held.count == 3 { for request in held.reversed() { if case .setArgs(let update) = request.message { pair.host.reply(to: request.id, .argsResult(ArgsResult(revision: update.revision))) } } }
            }
        }
        try await withThrowingTaskGroup(of: (Int, Message).self) { group in
            for i in 1...3 { group.addTask { (i, try await pair.channel.request(.setArgs(ArgsUpdate(story: story, args: [:], revision: i)))) } }
            for try await (i, answer) in group { #expect(answer == .argsResult(ArgsResult(revision: i))) }
        }
        await pair.channel.close()
    }

    @Test func eventsArriveInOrderAndEndWithTheConnection() async throws {
        let pair = try await Pair()
        let sent: [Message] = [.catalog(CatalogPayload(index: Data("{}".utf8), appleIndex: Data(), issues: [])), .log("one"), .log("two")]
        for message in sent { pair.host.send(message) }
        var seen: [Message] = []
        for await event in pair.channel.events {
            seen.append(event)
            if seen.count == sent.count { Task { await pair.channel.close() } }
        }
        #expect(seen == sent)
    }

    /// The first one describes the host; more could only fill the memory of the desktop.
    @Test func aSecondCatalogEndsTheConnection() async throws {
        let pair = try await Pair()
        let catalog = Message.catalog(CatalogPayload(index: Data("{}".utf8), appleIndex: Data(), issues: []))
        for _ in 0..<3 { pair.host.send(catalog) }
        var seen = 0
        for await _ in pair.channel.events { seen += 1 }
        #expect(seen == 1)
        #expect(await failure { try await pair.channel.request(.ping) } == WireFailure(.malformed, "The host sent a second catalog"))
        await pair.channel.close()
    }

    @Test func aHugeFailureIsCut() async throws {
        let pair = try await Pair()
        let huge = Message.failure(WireFailure(.storyFailed, String(repeating: "x", count: 1 << 20)))
        Task { for await request in pair.host.requests { pair.host.reply(to: request.id, huge) } }
        #expect(await failure { try await pair.channel.request(.capture(story)) } == WireFailure(.storyFailed, String(repeating: "x", count: SocketChannel.maxFailure)))
        // Nobody asked for this one, so it is an event and has the limit of an event.
        pair.host.send(huge)
        for await _ in pair.channel.events { Issue.record("a failure of 1 MB came through") }
        await pair.channel.close()
    }

    @Test func aFailureOfTheHostIsThrown() async throws {
        let pair = try await Pair()
        Task { for await request in pair.host.requests { pair.host.reply(to: request.id, .failure(WireFailure(.unknownStory, "no such story"))) } }
        #expect(await failure { try await pair.channel.request(.capture(story)) } == WireFailure(.unknownStory, "no such story"))
        await pair.channel.close()
    }

    @Test func whatTheHostCannotDoIsNotAsked() async throws {
        let pair = try await Pair(capabilities: [.liveArgs])
        #expect(await failure { try await pair.channel.request(.capture(story)) }?.code == .unsupported)
        await pair.channel.close()
    }

    @Test func aTimeoutAndACancellationTellTheHostToStop() async throws {
        let pair = try await Pair()
        var requests = pair.host.requests.makeAsyncIterator()
        #expect(await failure { try await pair.channel.request(.ping, timeout: .milliseconds(50)) }?.code == .timedOut)
        let late = try #require(await requests.next())
        #expect(await requests.next()?.message == .cancel(late.id))
        // Too late: nobody may be confused by it.
        pair.host.reply(to: late.id, .ok)

        let asking = Task { await failure { try await pair.channel.request(.capture(story)) } }
        let request = try #require(await requests.next())
        asking.cancel()
        #expect(await asking.value?.code == .cancelled)
        #expect(await requests.next()?.message == .cancel(request.id))
        await pair.channel.close()
    }

    @Test func anExchangeStreamsAndCancelsWhenItsConsumerStops() async throws {
        let pair = try await Pair()
        let profile = Message.profile(ProfileRequest(selection: Selection(story: story, args: [:]), scenario: .observe(durationMillis: 500)))
        var requests = pair.host.requests.makeAsyncIterator()
        let consumer = Task {
            for try await message in pair.channel.exchange(profile) where message == .profileEvent(.progress(completed: 2, total: 9)) { return }
        }
        let request = try #require(await requests.next())
        for i in 1...2 { pair.host.reply(to: request.id, .profileEvent(.progress(completed: i, total: 9))) }
        try await consumer.value
        #expect(await requests.next()?.message == .cancel(request.id))

        let failed = Task { await failure { for try await _ in pair.channel.exchange(profile) {} } }
        let second = try #require(await requests.next())
        pair.host.reply(to: second.id, .failure(WireFailure(.busy, "one at a time")))
        #expect(await failed.value?.code == .busy)
        await pair.channel.close()
    }

    @Test func cancellingExchangesKeepsTheirLastAnswer() async throws {
        let pair = try await Pair()
        let profile = ProfileRequest(selection: Selection(story: story, args: [:]), scenario: .observe(durationMillis: 500))
        var requests = pair.host.requests.makeAsyncIterator()
        let consumer = Task {
            var events: [ProfileEvent] = []
            for try await event in ChannelProfilingClient(pair.channel).profile(profile) { events.append(event) }
            return events
        }
        let request = try #require(await requests.next())
        // A plain request is not an exchange and goes on.
        let plain = Task { try await pair.channel.request(.capture(story)) }
        let capture = try #require(await requests.next())
        pair.host.reply(to: request.id, .profileEvent(.progress(completed: 1, total: 9)))
        await ChannelProfilingClient(pair.channel).cancel()
        #expect(await requests.next()?.message == .cancel(request.id))
        let partial = ProfileReport(outcome: .cancelled, startedAt: Date(timeIntervalSince1970: 0), durationMillis: 3, request: profile,
                                    context: ProfileContext(process: .current(title: "Kit")), series: [], spans: [])
        pair.host.reply(to: request.id, .profileEvent(.finished(partial)))
        #expect(try await consumer.value == [.progress(completed: 1, total: 9), .finished(partial)])
        pair.host.reply(to: capture.id, .ok)
        #expect(try await plain.value == .ok)
        // Nothing is open any more, so nothing is sent.
        await pair.channel.cancelExchanges()
        let last = Task { try await pair.channel.request(.ping) }
        let ping = try #require(await requests.next())
        #expect(ping.message == .ping)
        pair.host.reply(to: ping.id, .ok)
        _ = try await last.value
        await pair.channel.close()
    }

    @Test func everyWaiterGetsTheSameReasonWhenTheHostGoes() async throws {
        struct Dead: ChannelPeer {
            func postMortem() async -> String? { "it crashed with signal 11" }
            func stop() async {}
        }
        let raw = try await Pair(peer: Dead())
        let waiters = (0..<3).map { _ in Task { await failure { try await raw.channel.request(.capture(story)) } } }
        let stream = Task { await failure { for try await _ in raw.channel.exchange(.ping) {} } }
        var seen = 0
        for await _ in raw.host.requests { seen += 1; if seen == 4 { break } }
        raw.host.drop()
        for waiter in waiters + [stream] {
            #expect(await waiter.value == WireFailure(.disconnected, "Kit stopped: it crashed with signal 11"))
        }
        for await _ in raw.channel.events {}
        #expect(await failure { try await raw.channel.request(.ping) }?.message == "Kit stopped: it crashed with signal 11")
        await raw.channel.close()
    }

    @Test func theHostLearnsThatTheDesktopIsGone() async throws {
        let (gone, left) = AsyncStream.makeStream(of: Never.self)
        let pair = try await Pair(onDisconnect: { left.finish() })
        await pair.channel.close()
        await pair.channel.close()
        for await _ in gone {}
        var last: Message?
        for await request in pair.host.requests { last = request.message }
        #expect(last == .shutdown)
    }

    @Test(arguments: [Data([0, 0, 0, 0]), Data([0x7f, 0, 0, 0]), Data([0, 0, 0, 3]) + Data("nah".utf8)])
    func aMalformedFrameEndsTheConnection(bytes: Data) async throws {
        let raw = try await Raw()
        defer { close(raw.fd) }
        let waiting = Task { await failure { try await raw.channel.request(.ping) } }
        _ = try await raw.read()
        try raw.write(bytes)
        #expect(await waiting.value?.code == .malformed)
        for await _ in raw.channel.events {}
    }

    @Test func anOversizedEventEndsTheConnection() async throws {
        let raw = try await Raw()
        defer { close(raw.fd) }
        try raw.write(WireFormat.encode(Envelope(id: 1, message: .log(String(repeating: "x", count: SocketChannel.maxEvent)))))
        for await _ in raw.channel.events { Issue.record("delivered") }
        #expect(await failure { try await raw.channel.request(.ping) }?.code == .malformed)
    }

    @Test func anUnknownMessageIsAnsweredAndTheConnectionLives() async throws {
        let raw = try await Raw()
        defer { close(raw.fd) }
        let body = Data(#"{"id":41,"message":{"type":"teleport","payload":{}}}"#.utf8)
        try raw.write(Data([0, 0, 0, UInt8(body.count)]) + body)
        let answer = try await raw.read()
        #expect(answer.replyTo == 41)
        guard case .failure(let refused) = answer.message else { Issue.record("\(answer)"); return }
        #expect(refused.code == .unsupported)
        let asking = Task { try await raw.channel.request(.ping) }
        let ping = try await raw.read()
        try raw.write(WireFormat.encode(Envelope(id: 2, replyTo: ping.id, message: .ok)))
        #expect(try await asking.value == .ok)
        await raw.channel.close()
    }

    @Test func aHostThatStopsReadingCostsTheConnectionNotTheMemory() async throws {
        let raw = try await Raw()
        defer { close(raw.fd) }
        let big = Message.log(String(repeating: "x", count: 6 * 1024 * 1024))
        let all = (0..<6).map { _ in Task { await failure { try await raw.channel.request(big, timeout: .seconds(20)) } } }
        for one in all { #expect(await one.value?.code == .disconnected) }
    }
}

#if os(macOS)
/// A preview host in a few lines of Perl: a real process on the other end, with no build to wait for.
private struct ScriptHost {
    let url: URL
    init(_ body: String) throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("uilens-fake-host-\(UUID().uuidString).pl")
        try Data((Self.prelude + body).utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }
    func remove() { try? FileManager.default.removeItem(at: url) }

    private static let prelude = #"""
    #!/usr/bin/perl
    use strict; use IO::Socket::UNIX; $| = 1;
    my $s;
    sub put { my $j = shift; syswrite($s, pack("N", length $j) . $j); }
    sub get { my $h; read($s, $h, 4) == 4 or exit 0; my $b; read($s, $b, unpack("N", $h)); return $b; }
    sub id { $_[0] =~ /"id":(\d+)/; return $1; }
    sub join_desktop {
        $s = IO::Socket::UNIX->new($ENV{UILENS_SOCKET}) or die "no socket";
        put(qq({"id":0,"message":{"type":"hello","payload":{"version":{"major":1,"minor":0},"sdkVersion":"t","token":"$ENV{UILENS_TOKEN}","capabilities":["live-args"],)
          . qq("process":{"pid":$$,"title":"Fake","executable":"x","platform":"macOS","osVersion":"1","device":"d","configuration":"debug"}}}}));
        get();
    }

    """#
}

@Suite("Launching", .timeLimit(.minutes(1))) struct LaunchingTests {
    @Test func aHostIsStartedAskedAndStopped() async throws {
        let script = try ScriptHost(#"join_desktop(); while (1) { my $m = get(); put('{"id":1,"replyTo":' . id($m) . ',"message":{"type":"ok"}}') if $m =~ /ping/; }"#)
        defer { script.remove() }
        let channel = try await HostLauncher().launch(.executable(script.url))
        #expect(try await channel.request(.ping, timeout: .seconds(5)) == .ok)
        await channel.close()
        #expect(kill(channel.hello.process.pid, 0) == -1)
    }

    @Test func aCrashInTheMiddleOfARequestSaysWhatHappenedAndTheNextLaunchWorks() async throws {
        let script = try ScriptHost(#"join_desktop(); get(); print STDERR "Fatal error: index out of range\n"; kill 'SEGV', $$; sleep 5;"#)
        defer { script.remove() }
        for _ in 0..<2 {
            let channel = try await HostLauncher().launch(.executable(script.url))
            let reason = await failure { try await channel.request(.ping, timeout: .seconds(10)) }
            #expect(reason?.code == .disconnected)
            #expect(reason?.message.contains("signal 11") == true)
            #expect(reason?.message.contains("index out of range") == true)
            await channel.close()
        }
    }

    @Test func aHostThatIgnoresTheEndIsKilled() async throws {
        let script = try ScriptHost(#"$SIG{TERM} = 'IGNORE'; join_desktop(); while (1) { sleep 1; }"#)
        defer { script.remove() }
        let channel = try await HostLauncher().launch(.executable(script.url))
        await channel.close()
        #expect(kill(channel.hello.process.pid, 0) == -1)
    }

    @Test func aHostThatQuitsBeforeJoiningEndsTheLaunchAtOnce() async throws {
        let script = try ScriptHost(#"print STDERR "dyld: missing library\n"; exit 3;"#)
        defer { script.remove() }
        let started = ContinuousClock.now
        let reason = await failure { try await HostLauncher().launch(.executable(script.url)) }
        #expect(reason?.code == .disconnected)
        #expect(reason?.message.contains("status 3") == true)
        #expect(reason?.message.contains("missing library") == true)
        #expect(started.duration(to: .now) < .seconds(10))
    }

    @Test func aHostThatNeverJoinsIsStoppedAtTheTimeout() async throws {
        let script = try ScriptHost(#"print "pid $$\n"; sleep 60;"#)
        defer { script.remove() }
        let reason = await failure { try await HostLauncher().launch(.executable(script.url), timeout: .seconds(3)) }
        #expect(reason?.code == .timedOut)
        let pid = try #require(reason?.message.split(separator: " ").last.flatMap { Int32($0) })
        #expect(kill(pid, 0) == -1)
    }

    @Test func aCancelledLaunchStopsTheHost() async throws {
        let script = try ScriptHost("sleep 60;")
        defer { script.remove() }
        let launching = Task { await failure { try await HostLauncher().launch(.executable(script.url)) } }
        try await Task.sleep(for: .milliseconds(300))
        launching.cancel()
        #expect(await launching.value?.code == .cancelled)
    }

    /// `simctl install` runs like this: closing a project may cancel it, and a simulator may hang.
    @Test func aCommandIsStoppedWhenCancelledOrTooSlow() async throws {
        let sleep = URL(fileURLWithPath: "/bin/sleep")
        let cancelled = Task { await failure { try await ChildHost.finish(["60"], of: sleep, within: .seconds(30)) } }
        try await Task.sleep(for: .milliseconds(200))
        cancelled.cancel()
        #expect(await cancelled.value?.code == .cancelled)
        let start = ContinuousClock.now
        #expect(await failure { try await ChildHost.finish(["60"], of: sleep, within: .milliseconds(200)) }?.code == .timedOut)
        #expect(start.duration(to: .now) < .seconds(20))
        #expect(try await ChildHost.finish(["0"], of: sleep, within: .seconds(30)).status == 0)
        #expect(try await ChildHost.finish(["x"], of: sleep, within: .seconds(30)).status != 0)
    }

    @Test func aMissingExecutableIsNamed() async {
        let reason = await failure { try await HostLauncher().launch(.executable(URL(fileURLWithPath: "/nonexistent/KitPreview"))) }
        #expect(reason?.message.contains("/nonexistent/KitPreview") == true)
    }
}
#endif
