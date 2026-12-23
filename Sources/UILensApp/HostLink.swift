#if os(macOS)
import Foundation
import ImageIO
import Observation
import UILensCore
import UILensManager
import UILensProtocol

/// What a story looks like in the host right now, as far as the desktop knows.
struct Still {
    var image: CGImage
    var scale: Double
}

/// Keeps one connected host showing what the manager shows. One request at a time and only the
/// newest state, so a slider never builds up a queue: changes made meanwhile become the next request.
@MainActor
final class HostLink {
    /// Everything the host has to know about the story on the canvas.
    struct Shown: Equatable {
        var story: StoryId
        var instance: Int
        var environment: StoryEnvironment
        var args: [String: ArgValue]
    }

    static let timeout = Duration.seconds(10)
    /// A story that animates or loads looks different a moment after its last change.
    static let lateCapture = Duration.milliseconds(600)
    /// A capture is decoded into memory; the size in the file is the host's word.
    static let maxPixels = 64 << 20

    let channel: any HostChannel
    private let manager: ManagerState
    private let onStill: (StoryId, Still) -> Void
    /// Nil once the host answers again.
    private let onProblem: (String?) -> Void
    private let wake: AsyncStream<Void>, waker: AsyncStream<Void>.Continuation
    private var task: Task<Void, Never>?
    private var sent: Shown?
    private var revision = 0
    private var isStale = false
    private var lateCaptureAt: ContinuousClock.Instant?
    private var recovery: Task<Void, Never>?

    /// The host refuses changes while it measures, and a capture would spoil what it measures.
    var isPaused = false {
        didSet {
            // A profile may have mounted other instances.
            if oldValue, !isPaused { sent = nil }
            waker.yield()
        }
    }

    init(channel: any HostChannel, manager: ManagerState, onStill: @escaping (StoryId, Still) -> Void, onProblem: @escaping (String?) -> Void) {
        (self.channel, self.manager, self.onStill, self.onProblem) = (channel, manager, onStill, onProblem)
        (wake, waker) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    func start() { task = Task { [weak self] in await self?.run() } }

    func stop() {
        task?.cancel()
        recovery?.cancel()
        waker.finish()
    }

    /// The person used the interactive window, so the story may look different now.
    func storyMayHaveChanged() {
        isStale = true
        waker.yield()
    }

    private var wanted: Shown? {
        guard let instance = manager.current else { return nil }
        return Shown(story: instance.id, instance: instance.generation, environment: instance.environment, args: instance.args.overrides.mapValues(\.value))
    }

    private func run() async {
        var wakes = wake.makeAsyncIterator()
        while !Task.isCancelled {
            let next = withObservationTracking { wanted } onChange: { [waker] in waker.yield() }
            if isPaused || next == nil || (next == sent && !isStale) {
                if let late = lateCaptureAt, late <= .now, !isPaused { lateCaptureAt = nil; isStale = true; continue }
                guard await wakes.next() != nil else { return }
                continue
            }
            guard let next else { continue }
            do throws(WireFailure) {
                if next != sent {
                    try await send(next, after: sent)
                    sent = next
                    captureLate()
                }
                isStale = false
                try await capture(next.story)
                onProblem(nil)
            } catch {
                switch error.code {
                case .disconnected, .cancelled: return
                case .busy: try? await Task.sleep(for: .milliseconds(300))
                default:
                    // Not repeated until something changes, or a broken story would keep both sides busy.
                    sent = next
                    if error.code == .timedOut { waitForRecovery() }
                    onProblem(error.code == .timedOut ? "The preview host does not answer; a story may be blocking its main thread." : error.message)
                }
            }
        }
    }

    /// The host answers a ping as soon as the story gives the main thread back. It has done by then
    /// what it was asked before, so only the picture is missing.
    private func waitForRecovery() {
        guard recovery == nil else { return }
        recovery = Task { [weak self, channel] in
            let answer = try? await channel.request(.ping, timeout: .seconds(3600))
            self?.recovery = nil
            if answer != nil { self?.storyMayHaveChanged() }
        }
    }

    private func captureLate() {
        lateCaptureAt = .now + Self.lateCapture
        Task { [waker] in
            try? await Task.sleep(for: Self.lateCapture + .milliseconds(10))
            waker.yield()
        }
    }

    private func send(_ next: Shown, after last: Shown?) async throws(WireFailure) {
        guard let last, last.story == next.story, channel.welcome.capabilities.contains(.liveArgs) else {
            _ = try await channel.request(.select(Selection(story: next.story, args: next.args, environment: next.environment)), timeout: Self.timeout)
            return
        }
        if last.environment != next.environment { _ = try await channel.request(.setEnvironment(next.environment), timeout: Self.timeout) }
        if last.args != next.args {
            revision += 1
            let answer = try await channel.request(.setArgs(ArgsUpdate(story: next.story, args: next.args, revision: revision)), timeout: Self.timeout)
            guard case .argsResult(let result) = answer else { throw WireFailure(.malformed, "\(answer.type) does not answer set-args") }
            if let millis = result.renderMillis, millis.isFinite, (0...3_600_000).contains(millis) { manager.telemetry.record(.milliseconds(millis)) }
            for (name, reason) in result.rejected.sorted(by: { $0.key < $1.key }).prefix(20) { manager.note("\(name.prefix(200)) was not applied in the host: \(reason.prefix(500))") }
        }
        if last.instance != next.instance { _ = try await channel.request(.remount(next.story), timeout: Self.timeout) }
    }

    private func capture(_ story: StoryId) async throws(WireFailure) {
        guard channel.welcome.capabilities.contains(.capture) else { return }
        guard case .image(let answer) = try await channel.request(.capture(story), timeout: Self.timeout), answer.story == story else { return }
        onStill(story, try Self.still(answer))
    }

    static func still(_ answer: CapturedImage) throws(WireFailure) -> Still {
        guard let source = CGImageSourceCreateWithData(answer.png as CFData, nil), CGImageSourceGetType(source) as String? == "public.png",
              let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = facts[kCGImagePropertyPixelWidth] as? Int, let height = facts[kCGImagePropertyPixelHeight] as? Int else {
            throw WireFailure(.malformed, "The still image from the preview host is not readable")
        }
        guard width > 0, height > 0, width <= maxPixels, height <= maxPixels / width else { throw WireFailure(.malformed, "The still image of \(width)×\(height) pixels is too large to show") }
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw WireFailure(.malformed, "The still image from the preview host is not readable") }
        return Still(image: image, scale: answer.scale.isFinite ? min(max(answer.scale, 1), 4) : 2)
    }
}
#endif
