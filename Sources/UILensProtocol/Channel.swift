import Foundation

/// An accepted connection to one preview host. The desktop, the CLI and tests know only this.
public protocol HostChannel: Sendable {
    var hello: Hello { get }
    var welcome: Welcome { get }
    /// Messages that answer nothing: catalog, story status, actions, logs. Ends when the host is
    /// gone; there is one consumer.
    var events: AsyncStream<Message> { get }
    /// Sends and waits for the one answer. A `failure` answer, a lost connection, a missing
    /// capability and an elapsed timeout all throw. Cancelling the task cancels in the host.
    func request(_ message: Message, timeout: Duration) async throws(WireFailure) -> Message
    /// Sends and yields every answer up to the one that ends the exchange. Dropping the stream
    /// cancels in the host.
    func exchange(_ message: Message) -> AsyncThrowingStream<Message, any Error>
    /// Sends `cancel` for every exchange that is still open and keeps their streams: each still
    /// yields its own last answer. Dropping a stream would lose the partial profile report.
    func cancelExchanges() async
    /// Asks the host to quit, then closes. Safe to call twice.
    func close() async
}

extension HostChannel {
    /// A channel without it still ends: whoever cancels drops the stream after a grace period.
    public func cancelExchanges() async {}
}

/// Profiles through a connected host.
public struct ChannelProfilingClient: ProfilingClient {
    let channel: any HostChannel
    public init(_ channel: any HostChannel) { self.channel = channel }

    public func readiness() async -> ProfilingReadiness {
        channel.welcome.capabilities.contains(.profiling) ? .ready(channel.hello.process)
            : .unsupported("\(channel.hello.process.title) was built with UILens \(channel.hello.sdkVersion), which cannot profile")
    }

    public func cancel() async { await channel.cancelExchanges() }

    public func profile(_ request: ProfileRequest) -> AsyncThrowingStream<ProfileEvent, any Error> {
        let answers = channel.exchange(.profile(request))
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await answer in answers {
                        guard case .profileEvent(let event) = answer else { throw WireFailure(.malformed, "\(answer.type) does not answer a profile request") }
                        continuation.yield(event)
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
