import Foundation
import UILensCore

/// `uilens.json` in the root of a connected project: which development-only target to build and
/// what to watch. Paths are relative to the file. It names no machine-specific location, so it can
/// be committed.
public struct ProjectConfig: Hashable, Sendable, Codable {
    public static let fileName = "uilens.json"
    public static let schemaVersion = 1

    public var schemaVersion: Int
    /// Shown in the project list and as the catalog title.
    public var name: String
    public var host: HostTarget
    /// Directories whose changes rebuild the host.
    public var watch: [String]
    /// Golden images; nil means `Goldens` next to the host package or project.
    public var goldens: String?

    public init(name: String, host: HostTarget, watch: [String], goldens: String? = nil) {
        schemaVersion = Self.schemaVersion
        (self.name, self.host, self.watch, self.goldens) = (name, host, watch, goldens)
    }
}

/// The preview host target of a project.
public enum HostTarget: Hashable, Sendable {
    /// An executable product of a SwiftPM package; `package` is its directory.
    case swiftPM(package: String, product: String)
    /// An app scheme of an `.xcodeproj` or `.xcworkspace`.
    case xcode(container: String, scheme: String, platform: ApplePlatform, bundleId: String, productName: String?)
}

extension HostTarget: Codable {
    private enum CodingKeys: String, CodingKey { case kind, package, product, container, scheme, platform, bundleId, productName }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "swiftpm": self = .swiftPM(package: try c.decode(String.self, forKey: .package), product: try c.decode(String.self, forKey: .product))
        case "xcode":
            self = .xcode(container: try c.decode(String.self, forKey: .container), scheme: try c.decode(String.self, forKey: .scheme),
                          platform: try c.decode(ApplePlatform.self, forKey: .platform), bundleId: try c.decode(String.self, forKey: .bundleId),
                          productName: try c.decodeIfPresent(String.self, forKey: .productName))
        case let other: throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "Unknown host kind \"\(other)\"; expected swiftpm or xcode")
        }
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .swiftPM(let package, let product):
            try c.encode("swiftpm", forKey: .kind); try c.encode(package, forKey: .package); try c.encode(product, forKey: .product)
        case .xcode(let container, let scheme, let platform, let bundleId, let productName):
            try c.encode("xcode", forKey: .kind); try c.encode(container, forKey: .container); try c.encode(scheme, forKey: .scheme)
            try c.encode(platform, forKey: .platform); try c.encode(bundleId, forKey: .bundleId); try c.encodeIfPresent(productName, forKey: .productName)
        }
    }
}
