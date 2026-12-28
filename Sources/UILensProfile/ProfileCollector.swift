import Foundation
import UILensProtocol

/// Drives one profile to its report. Shared by the panel and `uilens profile`.
public enum ProfileCollector {
    /// Cancelling the calling task asks the host to stop and still returns the partial report the
    /// host sends then. A host that stays silent, after a cancel or past the request's own timeout,
    /// is given up after `grace`.
    public static func report(_ request: ProfileRequest, on client: any ProfilingClient, grace: Duration = .seconds(5),
                              progress: @escaping @Sendable (_ completed: Int, _ total: Int) async -> Void) async throws(WireFailure) -> ProfileReport {
        if let problem = request.problem { throw WireFailure(.malformed, problem) }
        guard !Task.isCancelled else { throw WireFailure(.cancelled, "Cancelled before the run started") }
        let (ends, end) = AsyncStream<Result<ProfileReport, WireFailure>>.makeStream(bufferingPolicy: .bufferingOldest(1))
        // Not a child task: iterating a stream in a cancelled task ends it at once, and with it
        // the partial report.
        let reading = Task {
            do {
                for try await event in client.profile(request) {
                    switch event {
                    case .progress(let completed, let total): await progress(completed, total)
                    case .finished(let report): end.yield(.success(report)); return
                    }
                }
                end.yield(.failure(WireFailure(.disconnected, "The preview host ended the run without a report")))
            } catch let failure as WireFailure { end.yield(.failure(failure)) } catch {
                end.yield(.failure(WireFailure(.internalError, "\(error)")))
            }
        }
        let watchdog = Task {
            // The host enforces the timeout itself; this is for one whose main thread hangs.
            guard (try? await Task.sleep(for: .milliseconds(request.timeoutMillis) + grace)) != nil else { return }
            end.yield(.failure(WireFailure(.timedOut, "The preview host did not answer within \(request.timeoutMillis) ms")))
        }
        defer { reading.cancel(); watchdog.cancel() }
        let result = await withTaskCancellationHandler {
            // In a task of its own for the same reason as `reading`.
            await Task { for await result in ends { return result }; return Result.failure(WireFailure(.internalError, "The run ended without a result")) }.value
        } onCancel: {
            Task {
                await client.cancel()
                try? await Task.sleep(for: grace)
                end.yield(.failure(WireFailure(.cancelled, "Cancelled; the preview host did not send what it had measured")))
            }
        }
        return try result.get()
    }
}
