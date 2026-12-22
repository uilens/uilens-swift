import Foundation

/// Something that can be launched as a preview host.
public enum HostArtifact: Hashable, Sendable {
    case executable(URL)
    /// A macOS `.app`; launched by its executable so the environment reaches it.
    case macApp(URL)
    case simulatorApp(URL, bundleId: String, device: String)
}
