import Foundation
import UILensCore
import UILensProtocol

/// Reports with known numbers. Nothing here was measured.
enum Fixture {
    static let story = try! StoryId("design-system/card--default")
    static let process = HostProcess(pid: 4242, title: "Kit Preview", executable: "/tmp/build/KitPreview", platform: .macOS,
                                     osVersion: "27.0.0", device: "Mac16,5", configuration: .debug)
    static let mount = MetricId(rawValue: "mount"), memory = MetricId(rawValue: "process.footprint"), fps = MetricId(rawValue: "fps"), gpu = MetricId(rawValue: "gpu")

    static func series(_ metric: MetricId, _ title: String, _ unit: MetricUnit, _ values: [Double], warmup: Int = 0, definition: String = "Defined by the fixture",
                       availability: Availability = .measured) -> MetricSeries {
        MetricSeries(metric: metric, title: title, unit: unit, definition: definition, availability: availability, samples: values.enumerated().map {
            ProfileSample(iteration: $0.offset, temperature: $0.offset == 0 && warmup > 0 ? .cold : .warm, warmup: $0.offset < warmup, value: $0.element)
        })
    }

    static func report(_ series: [MetricSeries], outcome: ProfileReport.Outcome = .completed, problem: String? = nil, selection: Selection = Selection(story: story),
                       scenario: ProfileScenario = .mount, process: HostProcess = process, toolchain: String? = "Swift 6.3", spans: [ProfileSpan] = [], label: String = "") -> ProfileReport {
        ProfileReport(outcome: outcome, problem: problem, startedAt: Date(timeIntervalSince1970: 1_767_225_600), durationMillis: 900,
                      request: ProfileRequest(selection: selection, scenario: scenario, warmup: 3, iterations: 5, label: label),
                      context: ProfileContext(process: process, toolchain: toolchain, commit: "abc"), series: series, spans: spans)
    }

    static func full(_ outcome: ProfileReport.Outcome = .completed, factor: Double = 1, label: String = "") -> ProfileReport {
        let times = [31.4, 14.9, 11.2, 8.31, 8.92, 8.05, 9.4, 8.6, 12.8, 8.22, 8.47, 8.75, 8.18, 8.9, 8.36, 9.1, 8.52, 8.61, 8.29, 8.8].map { $0 * factor }
        let bytes = times.indices.map { 61_800_000 + Double($0) * 42_000 + ($0 == 9 ? 900_000 : 0) }
        return report([
            series(mount, "Mount to first commit", .milliseconds, times, warmup: 3,
                   definition: "From before the instance is made until the run loop turn after its first Core Animation commit."),
            series(memory, "Memory footprint", .bytes, bytes, warmup: 3, definition: "phys_footprint of the host process after each iteration."),
            series(fps, "Frame rate", .framesPerSecond, times.map { _ in 118.4 }, warmup: 3, availability: .estimated("counted from display link callbacks, not presented frames")),
            series(gpu, "GPU time", .milliseconds, [], availability: .unsupported("macOS has no public API for the GPU time of one view")),
            series(MetricId(rawValue: "hitch"), "Hitch time", .milliseconds, [], availability: .unavailable("the window was covered")),
        ], outcome: outcome, spans: [ProfileSpan(name: "Main thread stall", iteration: 0, startMillis: 12.1, durationMillis: 63.2),
                                     ProfileSpan(name: "Main thread stall", iteration: 8, startMillis: 402.9, durationMillis: 51.0)], label: label)
    }
}

/// Plays a script, one step per event, and records what it was asked.
final class ScriptedClient: ProfilingClient, @unchecked Sendable {
    enum Step {
        case progress(Int, Int)
        case report(ProfileReport)
        case fail(WireFailure)
        /// Waits for `cancel()`, as a host in the middle of a run does.
        case untilCancelled
        case end
    }
    private let lock = NSLock()
    private var script: [Step]
    private var waiting: CheckedContinuation<Void, Never>?
    private var cancelled = false
    private var _requests: [ProfileRequest] = []
    private var _readiness: ProfilingReadiness
    var requests: [ProfileRequest] { lock.withLock { _requests } }
    var wasCancelled: Bool { lock.withLock { cancelled } }

    init(_ script: [Step], readiness: ProfilingReadiness = .ready(Fixture.process)) { (self.script, _readiness) = (script, readiness) }

    func set(_ script: [Step], readiness: ProfilingReadiness? = nil) {
        lock.withLock { self.script = script; cancelled = false; if let readiness { _readiness = readiness } }
    }
    func readiness() async -> ProfilingReadiness { lock.withLock { _readiness } }

    func profile(_ request: ProfileRequest) -> AsyncThrowingStream<ProfileEvent, any Error> {
        let steps = lock.withLock { _requests.append(request); return script }
        return AsyncThrowingStream { continuation in
            Task {
                for step in steps {
                    switch step {
                    case .progress(let done, let total): continuation.yield(.progress(completed: done, total: total))
                    case .report(let report): continuation.yield(.finished(report))
                    case .fail(let failure): continuation.finish(throwing: failure); return
                    case .untilCancelled: await self.waitForCancel()
                    case .end: break
                    }
                }
                continuation.finish()
            }
        }
    }

    func cancel() async {
        let resume = lock.withLock { () -> CheckedContinuation<Void, Never>? in cancelled = true; defer { waiting = nil }; return waiting }
        resume?.resume()
    }

    private func waitForCancel() async {
        await withCheckedContinuation { continuation in
            let now = lock.withLock { () -> Bool in if cancelled { return true }; waiting = continuation; return false }
            if now { continuation.resume() }
        }
    }
}

/// A connected host that answers profile requests from a ``ScriptedClient``.
final class FakeChannel: HostChannel, @unchecked Sendable {
    let hello: Hello
    let welcome: Welcome
    let events: AsyncStream<Message>
    let client: ScriptedClient
    private let lock = NSLock()
    private var _closed = false
    var closed: Bool { lock.withLock { _closed } }

    init(_ client: ScriptedClient, events: [Message], capabilities: [Capability] = [.profiling], ends: Bool = false) {
        (self.client, welcome) = (client, Welcome(version: .current, capabilities: capabilities))
        hello = Hello(token: "t", process: Fixture.process, capabilities: capabilities)
        self.events = AsyncStream { for event in events { $0.yield(event) }; if ends { $0.finish() } }
    }
    func request(_ message: Message, timeout: Duration) async throws(WireFailure) -> Message { .ok }
    func exchange(_ message: Message) -> AsyncThrowingStream<Message, any Error> {
        guard case .profile(let request) = message else { return AsyncThrowingStream { $0.finish() } }
        let events = client.profile(request)
        return AsyncThrowingStream { continuation in
            Task {
                do { for try await event in events { continuation.yield(.profileEvent(event)) }; continuation.finish() } catch { continuation.finish(throwing: error) }
            }
        }
    }
    func cancelExchanges() async { await client.cancel() }
    func close() async { lock.withLock { _closed = true } }
}

final class Lines: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func add(_ line: String) { lock.withLock { lines.append(line) } }
    var text: String { lock.withLock { lines.joined(separator: "\n") } }
}

struct TemporaryFolder: ~Copyable {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("uilens-profile-\(UUID().uuidString)")
    init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }
    func path(_ name: String) -> String { url.appendingPathComponent(name).path }
}
