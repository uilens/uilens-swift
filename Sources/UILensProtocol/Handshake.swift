import Foundation
import UILensCore

/// Version of the desktop–host protocol. A different major cannot talk; a different minor talks at
/// the lower of the two, because minors only add messages and capabilities.
public struct ProtocolVersion: Hashable, Sendable, Codable, Comparable, CustomStringConvertible {
    public var major: Int
    public var minor: Int
    public init(_ major: Int, _ minor: Int) { (self.major, self.minor) = (major, minor) }
    public static let current = ProtocolVersion(1, 0)
    public var description: String { "\(major).\(minor)" }
    public static func < (a: Self, b: Self) -> Bool { (a.major, a.minor) < (b.major, b.minor) }
}

/// Something a host can do. An open set: a name this build does not know is kept and ignored, so
/// a newer host still connects.
public struct Capability: RawRepresentable, Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(from decoder: any Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }
    public func encode(to encoder: any Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(rawValue) }
    public var description: String { rawValue }

    /// Args, environment and remount of a mounted story.
    public static let liveArgs = Capability(rawValue: "live-args")
    /// Callbacks of a story are reported as they happen.
    public static let actions = Capability(rawValue: "actions")
    /// Still images of the mounted story. Never a substitute for the interactive preview.
    public static let capture = Capability(rawValue: "capture")
    /// The interactive preview is a window of the host process that the desktop can place and raise.
    public static let previewWindow = Capability(rawValue: "preview-window")
    public static let profiling = Capability(rawValue: "profiling")
}

/// The host's first message.
public struct Hello: Hashable, Sendable, Codable {
    public var version: ProtocolVersion
    /// UILens release the host was compiled against.
    public var sdkVersion: String
    /// The one-time secret the desktop put into this host's environment.
    public var token: String
    public var process: HostProcess
    public var capabilities: [Capability]

    public init(version: ProtocolVersion = .current, sdkVersion: String = UILensVersion.current, token: String,
                process: HostProcess, capabilities: [Capability]) {
        (self.version, self.sdkVersion, self.token, self.process, self.capabilities) = (version, sdkVersion, token, process, capabilities)
    }
}

/// What a host knows about its own process. Everything measured or shown belongs to this process,
/// never to the desktop.
public struct HostProcess: Hashable, Sendable, Codable {
    public enum Configuration: String, Hashable, Sendable, Codable { case debug, optimized }
    public var pid: Int32
    public var title: String
    public var executable: String
    public var platform: ApplePlatform
    public var osVersion: String
    /// Hardware or simulator model, e.g. `Mac16,5` or `iPhone18,1 (simulator)`.
    public var device: String
    public var configuration: Configuration

    public init(pid: Int32, title: String, executable: String, platform: ApplePlatform, osVersion: String, device: String, configuration: Configuration) {
        (self.pid, self.title, self.executable, self.platform) = (pid, title, executable, platform)
        (self.osVersion, self.device, self.configuration) = (osVersion, device, configuration)
    }
}

/// The desktop's answer to an accepted ``Hello``.
public struct Welcome: Hashable, Sendable, Codable {
    public var version: ProtocolVersion
    public var capabilities: [Capability]
    public init(version: ProtocolVersion, capabilities: [Capability]) { (self.version, self.capabilities) = (version, capabilities) }
}

public enum UILensVersion {
    /// Version of this source tree; packaging and the SDK bundled with the desktop use the same value.
    public static let current = "0.1.0-alpha.1"
}

/// Variables the desktop sets when it launches a host. The token travels in the environment, not
/// in the arguments, because `ps` shows arguments to every user.
public enum HostVariables {
    public static let socket = "UILENS_SOCKET"
    public static let token = "UILENS_TOKEN"
    /// Recorded with measurements; the host cannot find these out itself.
    public static let toolchain = "UILENS_TOOLCHAIN"
    public static let commit = "UILENS_COMMIT"
}

/// Decides whether a host may join. Pure, so every refusal is unit-tested.
public enum Negotiation {
    public static func answer(_ hello: Hello, token expected: String, supported: [Capability],
                              version: ProtocolVersion = .current) -> Result<Welcome, WireFailure> {
        // The token first: a stranger learns nothing about versions.
        guard !expected.isEmpty, sameSecret(hello.token, expected) else {
            return .failure(WireFailure(.unauthorized, "This process was not started by this UILens Desktop"))
        }
        guard hello.version.major == version.major else {
            return .failure(WireFailure(.incompatibleVersion, "The preview host speaks protocol \(hello.version) (UILens \(hello.sdkVersion)); "
                + "this desktop speaks \(version). Rebuild the host with the SDK of this desktop: uilens build --clean"))
        }
        return .success(Welcome(version: min(hello.version, version), capabilities: supported.filter(hello.capabilities.contains)))
    }

    /// Takes the same time wherever the strings differ.
    static func sameSecret(_ a: String, _ b: String) -> Bool {
        let (a, b) = (Array(a.utf8), Array(b.utf8))
        guard a.count == b.count else { return false }
        return zip(a, b).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
}
