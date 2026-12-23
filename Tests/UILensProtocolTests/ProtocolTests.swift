import Foundation
import Testing
import UILensCore
@testable import UILensProtocol

private let story = try! StoryId("kit/button--default")
private let process = HostProcess(pid: 42, title: "Kit", executable: "/tmp/KitPreview", platform: .macOS, osVersion: "27.0", device: "Mac16,5", configuration: .debug)
private func hello(_ version: ProtocolVersion = .current, token: String = "secret", _ capabilities: [Capability] = [.liveArgs, .capture]) -> Hello {
    Hello(version: version, token: token, process: process, capabilities: capabilities)
}

@Suite("Handshake") struct HandshakeTests {
    @Test func agreesOnTheLowerMinorAndTheSharedCapabilities() throws {
        let future = Capability(rawValue: "teleport")
        let welcome = try Negotiation.answer(hello(ProtocolVersion(1, 7), [.liveArgs, future]), token: "secret",
                                             supported: [.liveArgs, .profiling], version: ProtocolVersion(1, 2)).get()
        #expect(welcome.version == ProtocolVersion(1, 2))
        #expect(welcome.capabilities == [.liveArgs])
    }

    @Test func refusesAnotherMajorWithAWayOut() {
        guard case .failure(let failure) = Negotiation.answer(hello(ProtocolVersion(2, 0)), token: "secret", supported: []) else { Issue.record("accepted"); return }
        #expect(failure.code == .incompatibleVersion)
        #expect(failure.message.contains("uilens build --clean"))
    }

    @Test(arguments: ["", "secreT", "secret2"]) func refusesAWrongTokenBeforeLookingAtTheVersion(token: String) {
        guard case .failure(let failure) = Negotiation.answer(hello(ProtocolVersion(9, 0), token: token), token: "secret", supported: []) else { Issue.record("accepted"); return }
        #expect(failure.code == .unauthorized)
    }

    @Test func anEmptyExpectedTokenAdmitsNobody() {
        guard case .failure = Negotiation.answer(hello(token: ""), token: "", supported: []) else { Issue.record("accepted"); return }
    }
}

@Suite("Frames") struct FrameTests {
    static let selection = Selection(story: story, args: ["title": .text("Hi"), "size": .decimal(1.5)])
    static let report = ProfileReport(outcome: .cancelled, problem: "asked", startedAt: Date(timeIntervalSince1970: 1_700_000_000.123), durationMillis: 12.5,
                                      request: ProfileRequest(selection: selection, scenario: .argChange(arg: "size", values: [.decimal(1), .decimal(2)])),
                                      context: ProfileContext(process: process, toolchain: "6.4", commit: nil),
                                      series: [MetricSeries(metric: MetricId(rawValue: "x"), title: "X", unit: .milliseconds, definition: "d", availability: .unsupported("why")),
                                               MetricSeries(metric: MetricId(rawValue: "y"), title: "Y", unit: .bytes, definition: "d", availability: .estimated("how"),
                                                            samples: [ProfileSample(iteration: 0, temperature: .cold, warmup: true, value: 3)])],
                                      spans: [ProfileSpan(name: "stall", iteration: 0, startMillis: 1, durationMillis: 300)])
    static let messages: [Message] = [
        .hello(hello()), .welcome(Welcome(version: .current, capabilities: [.actions])),
        .catalog(CatalogPayload(index: Data("{}".utf8), appleIndex: Data([0, 255]), issues: ["dup"])),
        .storyStatus(StoryStatus(story: story, phase: .failed, message: "no nib", width: 10, height: 20)),
        .action(ActionRecord(story: story, name: "onTap", arguments: ["1"], time: Date(timeIntervalSince1970: 1))),
        .profileEvent(.progress(completed: 1, total: 3)), .profileEvent(.finished(report)), .log("line"),
        .select(selection), .setArgs(ArgsUpdate(story: story, args: ["on": .boolean(true)], revision: 3)),
        .setEnvironment(StoryEnvironment()), .remount(story), .window(WindowPlacement(x: 1, y: 2, width: 3, height: 4)),
        .capture(story), .profile(ProfileRequest(selection: selection, scenario: .observe(durationMillis: 500))), .cancel(7), .ping, .shutdown,
        .ok, .argsResult(ArgsResult(revision: 3, rejected: ["on": "no"], renderMillis: 2)), .image(CapturedImage(story: story, png: Data([1]), scale: 2)),
        .failure(WireFailure(.busy, "one at a time")),
    ]

    @Test func everyMessageSurvivesTheRoundTripInAnyChunking() throws {
        var stream = Data()
        for (i, message) in Self.messages.enumerated() { stream += try WireFormat.encode(Envelope(id: UInt64(i), replyTo: 9, message: message)) }
        for chunk in [1, 7, 4096] {
            var reader = FrameReader(), seen: [Message] = [], rest = stream[...]
            while !rest.isEmpty {
                reader.append(Data(rest.prefix(chunk)))
                rest = rest.dropFirst(chunk)
                while let body = try reader.next() { seen.append(try WireFormat.decode(body).message) }
            }
            #expect(seen == Self.messages)
        }
    }

    @Test func anUnknownMessageIsKeptNotFatal() throws {
        let envelope = try WireFormat.decode(Data(#"{"id":4,"message":{"type":"teleport","payload":{"x":1}}}"#.utf8))
        #expect(envelope == Envelope(id: 4, message: .unknown("teleport")))
    }

    @Test(arguments: [Data([0, 0, 0, 0]), Data([255, 255, 255, 255, 1]), Data([0, 0, 0, 11] + [UInt8](repeating: 65, count: 11))])
    func emptyAndOversizedFramesEndTheConnection(bytes: Data) {
        var reader = FrameReader(limit: 10)
        reader.append(bytes)
        #expect(throws: WireFailure.self) { try reader.next() }
    }

    @Test func aFrameWaitsForItsLastByte() throws {
        let frame = try WireFormat.encode(Envelope(id: 1, message: .ping))
        var reader = FrameReader()
        reader.append(frame.dropLast())
        #expect(try reader.next() == nil)
        reader.append(frame.suffix(1))
        #expect(try reader.next() != nil)
    }

    @Test func garbageIsMalformed() {
        #expect(throws: WireFailure.self) { try WireFormat.decode(Data("hi".utf8)) }
    }

    @Test func longActionArgumentsAreCut() {
        let record = ActionRecord(story: story, name: "a", arguments: [String(repeating: "x", count: 10_000)], time: Date())
        #expect(record.arguments[0].count == ActionRecord.maxArgument)
    }
}

@Suite("Profile requests") struct ProfileRequestTests {
    @Test func refusesImpossibleRequests() {
        let selection = Selection(story: story)
        #expect(ProfileRequest(selection: selection).problem == nil)
        #expect(ProfileRequest(selection: selection, iterations: 0).problem != nil)
        #expect(ProfileRequest(selection: selection, warmup: -1).problem != nil)
        #expect(ProfileRequest(selection: selection, timeoutMillis: 0).problem != nil)
        #expect(ProfileRequest(selection: selection, scenario: .observe(durationMillis: 0)).problem != nil)
        #expect(ProfileRequest(selection: selection, scenario: .argChange(arg: "a", values: [.integer(1), .integer(1)])).problem != nil)
    }
}
