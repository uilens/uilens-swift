#if os(macOS)
import Foundation
import UILensProtocol

/// Starts a preview host and waits until it has joined.
public struct HostLauncher: Sendable {
    /// Recorded by the host with every measurement.
    public var toolchain: String?
    public var commit: String?
    public init(toolchain: String? = nil, commit: String? = nil) { (self.toolchain, self.commit) = (toolchain, commit) }

    /// Launches `artifact` with a fresh socket and token. The host is stopped if it does not join in
    /// time, and when the channel closes.
    public func launch(_ artifact: HostArtifact, timeout: Duration = .seconds(20)) async throws(WireFailure) -> any HostChannel {
        throw WireFailure(.unsupported, "Not implemented yet (T9.1)")
    }
}
#endif
