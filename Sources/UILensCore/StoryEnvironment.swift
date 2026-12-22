import Foundation

/// Environment a story renders in, owned by the catalog and applied by every host. It lives in the
/// core because UILens Desktop sends it to a preview host in another process.
public struct StoryEnvironment: Hashable, Sendable, Codable {
    public enum Appearance: String, Codable, Sendable, CaseIterable { case system, light, dark }
    public var appearance: Appearance = .system
    public var localeIdentifier = "en_US"
    public var rightToLeft = false
    /// A `DynamicTypeSize` case name such as `large` or `accessibility3`.
    public var dynamicTypeSize = "large"
    public var reduceMotion = false
    /// Mock clock: stories read time from here, never from the wall clock.
    public var now = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01T00:00:00Z
    public init() {}
}
