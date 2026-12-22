import Observation
import UILensProtocol

/// State of the Profiling panel. The client outlives host relaunches: it always talks to the host
/// that is connected now.
@MainActor
@Observable
public final class ProfilingModel {
    @ObservationIgnored public let client: any ProfilingClient
    public init(client: any ProfilingClient) { self.client = client }
}
