import Foundation

/// Where a story's golden image lives. Every axis that changes pixels for reasons other than a
/// regression is part of the path, so a golden is only ever compared with a capture made under the
/// same conditions; a capture with no matching golden is skipped, never failed.
public struct GoldenKey: Hashable, Sendable, Codable {
    public var platform: String
    public var osMajor: Int
    public var idiom: String
    public var renderer: SourceKind
    public var appearance: String
    /// `fit` for stories laid out at their own size, else `WIDTHxHEIGHT` in points.
    public var viewport: String
    public var scale: Int
    public var story: StoryId

    public init(platform: String, osMajor: Int, idiom: String, renderer: SourceKind, appearance: String,
                viewport: Viewport?, scale: Int, story: StoryId) {
        (self.platform, self.osMajor, self.idiom, self.renderer) = (platform, osMajor, idiom, renderer)
        (self.appearance, self.scale, self.story) = (appearance, scale, story)
        self.viewport = viewport.map { "\($0.width)x\($0.height)" } ?? "fit"
    }

    /// Relative to the goldens root, such as
    /// `macos-27/mac/light@2x/fit/design-system.card--default.swiftui.png`.
    public var relativePath: String {
        "\(platform)-\(osMajor)/\(idiom)/\(appearance)@\(scale)x/\(viewport)/\(story.fileSlug).\(renderer.rawValue).png"
    }

    /// The same key with the story and appearance only: names artifacts inside a test's folder.
    public var artifactName: String { "\(story.fileSlug)-\(appearance)" }
}

extension StoryId {
    /// The ID with `/` replaced, safe as one path component.
    public var fileSlug: String { value.replacingOccurrences(of: "/", with: ".") }
}

/// One line of `captures.jsonl`: a snapshot taken where pixel-diff is not available (iOS), left
/// for the probe to compare on the Mac.
public struct SnapshotCapture: Hashable, Sendable, Codable {
    public var test: TestId
    public var key: GoldenKey
    /// Absolute path of the captured PNG.
    public var actual: String
    /// The goldens root the test named; the probe's `--goldens` applies when it is missing.
    public var goldens: String?
    public init(test: TestId, key: GoldenKey, actual: String, goldens: String? = nil) {
        (self.test, self.key, self.actual, self.goldens) = (test, key, actual, goldens)
    }
}

/// Environment and folders shared by snapshot tests and the probe.
public enum SnapshotSettings {
    /// `1` writes goldens instead of comparing. Nothing else ever writes one.
    public static let recordKey = "UILENS_RECORD"
    /// Absolute folder for expected, actual and diff images, one subfolder per test.
    public static let artifactsKey = "UILENS_ARTIFACTS"
    /// Absolute folder for captures the probe compares later (iOS).
    public static let capturesKey = "UILENS_CAPTURES"
    public static let capturesManifest = "captures.jsonl"

    public static func isRecording(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        environment[recordKey] == "1"
    }

    /// The folder of one test's artifacts: its ID with anything but `[A-Za-z0-9._-]` replaced.
    public static func artifactFolder(for test: TestId) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        return String(test.value.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" })
    }
}

extension TestId {
    /// Swift Testing IDs end with the source location (`Module.Suite/name()/File.swift:12:6`),
    /// which moves whenever lines are added above the test. The stable ID drops it.
    public static func stable(_ raw: String) -> TestId {
        var parts = raw.split(separator: "/", omittingEmptySubsequences: false)
        if let last = parts.last, last.range(of: #"^[^/]+\.swift:\d+:\d+$"#, options: .regularExpression) != nil {
            parts.removeLast()
        }
        return TestId(parts.joined(separator: "/"))
    }
}
