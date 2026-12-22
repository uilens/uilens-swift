import Foundation

/// Outcome of the last Mode B rebuild. The watcher writes it to `status.json` in the host's state
/// directory and the host polls it; a missing file means no watcher is running.
public struct ReloadStatus: Codable, Hashable, Sendable {
    public enum Phase: String, Codable, Sendable { case idle, building, succeeded, failed }

    public struct Diagnostic: Codable, Hashable, Sendable {
        public var file: String
        public var line: Int
        public var column: Int
        public var message: String
        public init(file: String, line: Int, column: Int, message: String) {
            (self.file, self.line, self.column, self.message) = (file, line, column, message)
        }
    }

    public var phase: Phase
    /// How the new code reached the host; always "relaunch" (restart-only Mode B).
    public var path: String
    public var message: String
    public var diagnostics: [Diagnostic]
    public var buildMillis: Int?
    public var firstBuildMillis: Int?
    public var changed: [String]
    /// Counts finished builds, so a host can tell a new result from one it has already seen.
    public var generation: Int
    public var hostPID: Int32?
    /// The watcher honours `ReloadControl.paused`; echoed so the host shows the real state.
    public var paused: Bool

    public init(phase: Phase, path: String = "relaunch", message: String = "", diagnostics: [Diagnostic] = [],
                buildMillis: Int? = nil, firstBuildMillis: Int? = nil, changed: [String] = [], generation: Int = 0,
                hostPID: Int32? = nil, paused: Bool = false) {
        (self.phase, self.path, self.message, self.diagnostics) = (phase, path, message, diagnostics)
        (self.buildMillis, self.firstBuildMillis, self.changed) = (buildMillis, firstBuildMillis, changed)
        (self.generation, self.hostPID, self.paused) = (generation, hostPID, paused)
    }

    // Older or hand-written status files may lack the newer keys; they only need `phase`.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        phase = try c.decode(Phase.self, forKey: .phase)
        path = try c.decodeIfPresent(String.self, forKey: .path) ?? "relaunch"
        message = try c.decodeIfPresent(String.self, forKey: .message) ?? ""
        diagnostics = try c.decodeIfPresent([Diagnostic].self, forKey: .diagnostics) ?? []
        buildMillis = try c.decodeIfPresent(Int.self, forKey: .buildMillis)
        firstBuildMillis = try c.decodeIfPresent(Int.self, forKey: .firstBuildMillis)
        changed = try c.decodeIfPresent([String].self, forKey: .changed) ?? []
        generation = try c.decodeIfPresent(Int.self, forKey: .generation) ?? 0
        hostPID = try c.decodeIfPresent(Int32.self, forKey: .hostPID)
        paused = try c.decodeIfPresent(Bool.self, forKey: .paused) ?? false
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}

/// What the host asks of the watcher, written to `control.json` next to `status.json`.
public struct ReloadControl: Codable, Hashable, Sendable {
    /// Watch opt-out: changes are noted but not built until resumed.
    public var paused: Bool
    /// Bumped by the manual Reload button; the watcher rebuilds whenever it grows.
    public var reloadRequests: Int

    public init(paused: Bool = false, reloadRequests: Int = 0) { (self.paused, self.reloadRequests) = (paused, reloadRequests) }
}

/// One measured interval, appended as a JSON line to `timings.jsonl` in the state directory.
public struct ReloadTiming: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// The watcher's first build after it starts.
        case firstBuild = "first-build"
        /// From the first saved change of a batch to the relaunched host's first frame of the story.
        case changeToPreview = "change-to-preview"
        /// From a control change to the next frame (Mode A).
        case argToFrame = "arg-to-frame"
        case build
    }
    public var kind: Kind
    public var millis: Int
    public var story: String?

    public init(kind: Kind, millis: Int, story: String? = nil) { (self.kind, self.millis, self.story) = (kind, millis, story) }

    /// Appends the timing; a write failure is ignored because timings are diagnostics only.
    public func append(to url: URL) {
        guard var line = try? JSONEncoder().encode(self) else { return }
        line.append(0x0A)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: line)
        } else {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? line.write(to: url)
        }
    }
}

/// File names shared by the watcher and the hosts inside one state directory.
public enum ReloadFiles {
    public static let status = "status.json"
    public static let control = "control.json"
    public static let timings = "timings.jsonl"
    public static let snapshot = "manager.json"
}
