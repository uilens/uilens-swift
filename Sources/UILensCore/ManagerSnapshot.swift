import Foundation

public enum CanvasBackground: String, Codable, Hashable, Sendable, CaseIterable { case light = "Light", dark = "Dark", checkerboard = "Checkerboard", custom = "Custom" }
public enum CanvasPosition: String, Codable, Hashable, Sendable, CaseIterable { case center = "Center", left = "Left", right = "Right", top = "Top", bottom = "Bottom" }
public enum ZoomMode: String, Codable, Hashable, Sendable, CaseIterable { case percent = "Percent", fit = "Fit", pixels = "Pixels" }

/// How the canvas shows one story. View state of the manager: the story never sees it, so zoom,
/// grid and background can never change a component's layout or args.
public struct CanvasSettings: Hashable, Sendable, Codable {
    public static let zoomSteps = [25, 50, 75, 100, 125, 150, 200, 300, 400]
    public static let gridSteps = [4, 8, 10, 16, 20, 24, 32, 40]

    public var background: CanvasBackground = .light
    /// ARGB, as KMP stores it (signed 32-bit).
    public var custom: Int32 = Int32(bitPattern: 0xFF80_8080)
    public var grid = false
    public var gridStep = 8
    public var position: CanvasPosition = .center
    public var zoom = 100
    public var zoomMode: ZoomMode?
    /// Apple extension: pan offset in canvas points. KMP has no pan and ignores the key.
    public var panX: Double = 0
    public var panY: Double = 0

    public init() {}

    public func zoomMode(for viewport: Viewport?) -> ZoomMode {
        viewport == nil ? (zoomMode == .pixels ? .pixels : .percent) : (zoomMode ?? .fit)
    }

    public var customColor: RGBAColor {
        let raw = UInt32(bitPattern: custom)
        return RGBAColor(red: Double((raw >> 16) & 0xFF) / 255, green: Double((raw >> 8) & 0xFF) / 255,
                         blue: Double(raw & 0xFF) / 255, alpha: Double(raw >> 24) / 255)
    }

    private enum CodingKeys: String, CodingKey { case background, custom, grid, gridStep, position, zoom, zoomMode, panX, panY }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        background = try c.decodeIfPresent(CanvasBackground.self, forKey: .background) ?? .light
        custom = try c.decodeIfPresent(Int32.self, forKey: .custom) ?? custom
        grid = try c.decodeIfPresent(Bool.self, forKey: .grid) ?? false
        gridStep = try c.decodeIfPresent(Int.self, forKey: .gridStep) ?? 8
        position = try c.decodeIfPresent(CanvasPosition.self, forKey: .position) ?? .center
        zoom = try c.decodeIfPresent(Int.self, forKey: .zoom) ?? 100
        zoomMode = try c.decodeIfPresent(ZoomMode.self, forKey: .zoomMode)
        panX = try c.decodeIfPresent(Double.self, forKey: .panX) ?? 0
        panY = try c.decodeIfPresent(Double.self, forKey: .panY) ?? 0
    }
}

/// Saved manager state. The first four fields are KMP's `ManagerSnapshot`; the rest are the Apple
/// extension needed to come back to the same view after a Mode B relaunch. Unknown keys are
/// ignored and a missing key takes its default, so either tool can read the other's file.
public struct ManagerSnapshot: Hashable, Sendable, Codable {
    /// Bumped when an extension field changes meaning; the KMP fields never change.
    public static let formatVersion = 1

    public var selected: StoryId?
    public var collapsed: [[String]] = []
    public var tags: [String] = []
    public var canvas: [StoryId: CanvasSettings] = [:]

    public var formatVersion = ManagerSnapshot.formatVersion
    /// Overridden args per story, with the declaration they were made against.
    public var args: [StoryId: [String: SavedArg]] = [:]
    public var search = ""
    public var platforms: [ApplePlatform] = []
    public var sideTab = "controls"
    public var appearance = "system"
    public var windowFrame: [Double]?
    public var treeScroll: Double?
    /// The test selected in the Tests panel, so a Mode B relaunch keeps showing its details.
    public var selectedTest: TestId?
    /// Named variants saved by the user: story → name → values.
    public var variants: [StoryId: [String: [String: ArgValue]]] = [:]

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case selected, collapsed, tags, canvas, formatVersion, args, search, platforms, sideTab, appearance, windowFrame, treeScroll, variants, selectedTest
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        selected = try? c.decodeIfPresent(StoryId.self, forKey: .selected)
        collapsed = (try? c.decodeIfPresent([[String]].self, forKey: .collapsed)) ?? []
        tags = (try? c.decodeIfPresent([String].self, forKey: .tags)) ?? []
        canvas = Self.decodeMap(c, .canvas)
        formatVersion = (try? c.decodeIfPresent(Int.self, forKey: .formatVersion)) ?? ManagerSnapshot.formatVersion
        args = Self.decodeMap(c, .args)
        search = (try? c.decodeIfPresent(String.self, forKey: .search)) ?? ""
        platforms = (try? c.decodeIfPresent([ApplePlatform].self, forKey: .platforms)) ?? []
        sideTab = (try? c.decodeIfPresent(String.self, forKey: .sideTab)) ?? "controls"
        appearance = (try? c.decodeIfPresent(String.self, forKey: .appearance)) ?? "system"
        windowFrame = try? c.decodeIfPresent([Double].self, forKey: .windowFrame)
        treeScroll = try? c.decodeIfPresent(Double.self, forKey: .treeScroll)
        variants = Self.decodeMap(c, .variants)
        selectedTest = try? c.decodeIfPresent(TestId.self, forKey: .selectedTest)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(selected, forKey: .selected)
        try c.encode(collapsed, forKey: .collapsed)
        try c.encode(tags, forKey: .tags)
        try c.encode(Dictionary(uniqueKeysWithValues: canvas.map { ($0.key.value, $0.value) }), forKey: .canvas)
        try c.encode(formatVersion, forKey: .formatVersion)
        try c.encode(Dictionary(uniqueKeysWithValues: args.map { ($0.key.value, $0.value) }), forKey: .args)
        try c.encode(search, forKey: .search)
        try c.encode(platforms, forKey: .platforms)
        try c.encode(sideTab, forKey: .sideTab)
        try c.encode(appearance, forKey: .appearance)
        try c.encodeIfPresent(windowFrame, forKey: .windowFrame)
        try c.encodeIfPresent(treeScroll, forKey: .treeScroll)
        try c.encode(Dictionary(uniqueKeysWithValues: variants.map { ($0.key.value, $0.value) }), forKey: .variants)
        try c.encodeIfPresent(selectedTest, forKey: .selectedTest)
    }

    // A story map is written with string keys (as KMP does). An entry for an unreadable ID or value
    // is dropped alone instead of losing the whole map.
    private static func decodeMap<V: Decodable>(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> [StoryId: V] {
        guard let raw = try? c.decodeIfPresent([String: Lossy<V>].self, forKey: key) else { return [:] }
        var out: [StoryId: V] = [:]
        for (k, v) in raw { if let id = try? StoryId(k), let value = v.value { out[id] = value } }
        return out
    }

    /// Reads a saved file. An unreadable file only warns, as in KMP.
    public static func restore(_ data: Data?, warn: (String) -> Void) -> ManagerSnapshot {
        guard let data else { return ManagerSnapshot() }
        do { return try JSONDecoder().decode(ManagerSnapshot.self, from: data) } catch {
            warn("The saved state of the manager cannot be read and is ignored: \(error.localizedDescription)")
            return ManagerSnapshot()
        }
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}

/// An overridden arg value together with the spec it was valid for, so a restore can tell a
/// still-compatible override from one whose declaration changed.
public struct SavedArg: Hashable, Sendable, Codable {
    public var spec: ArgSpec
    public var value: ArgValue
    public init(spec: ArgSpec, value: ArgValue) { (self.spec, self.value) = (spec, value) }
}

struct Lossy<V: Decodable>: Decodable {
    let value: V?
    init(from decoder: Decoder) throws { value = try? V(from: decoder) }
}

/// The outcome of re-applying saved overrides to the current declarations.
public struct RestoreReport: Hashable, Sendable {
    public var kept: [String: ArgValue] = [:]
    public var dropped: [String: String] = [:]
}

extension SavedArg {
    /// Keeps saved overrides whose name and spec still match and whose value still validates;
    /// everything else restarts from its default, with the reason recorded for a notice.
    public static func restore(_ saved: [String: SavedArg], against specs: [ArgSpec]) -> RestoreReport {
        var report = RestoreReport()
        let byName = Dictionary(uniqueKeysWithValues: specs.map { ($0.name, $0) })
        for (name, item) in saved {
            guard let spec = byName[name] else { report.dropped[name] = "the story no longer declares it"; continue }
            guard spec == item.spec else { report.dropped[name] = "its declaration changed"; continue }
            do { report.kept[name] = try spec.validate(item.value) } catch { report.dropped[name] = error.reason }
        }
        return report
    }
}
