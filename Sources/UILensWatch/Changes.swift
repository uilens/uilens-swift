import Foundation

/// Which saved files can change a preview: allowlisted roots only, source and Interface Builder
/// files, asset catalogs and token files, never build output or editor scratch files.
public struct PathFilter: Sendable {
    public let roots: [String]
    public var extensions: Set<String> = ["swift", "xib", "storyboard"]
    public var tokenFileSuffixes: [String] = ["tokens.json"]
    /// Path components whose subtree is build output, tool state or VCS data.
    public var ignoredComponents: Set<String> = [".build", "DerivedData", ".uilens", ".git", ".swiftpm", "xcuserdata", "node_modules"]

    public init(roots: [String]) {
        self.roots = roots.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
    }

    public func accepts(_ path: String) -> Bool {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        guard roots.contains(where: { standardized == $0 || standardized.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") }) else { return false }
        let components = standardized.split(separator: "/").map(String.init)
        guard let name = components.last, !components.contains(where: ignoredComponents.contains) else { return false }
        // Editors write `.name.swp`, `.#name` and `name~` next to the real file during a save.
        if name.hasPrefix(".") || name.hasSuffix("~") { return false }
        if components.contains(where: { $0.hasSuffix(".xcassets") }) { return true }
        if tokenFileSuffixes.contains(where: { name.hasSuffix($0) }) { return true }
        return extensions.contains((name as NSString).pathExtension.lowercased())
    }
}

/// Changed files to rebuild for, and when the first of them was saved (the start of the
/// change-to-preview timing).
public struct ChangeBatch: Hashable, Sendable {
    public var paths: [String]
    public var firstChangeAt: Date
    /// Set for the manual Reload button: rebuild even though no file changed.
    public var manual: Bool

    public init(paths: [String], firstChangeAt: Date, manual: Bool = false) {
        (self.paths, self.firstChangeAt, self.manual) = (paths.sorted(), firstChangeAt, manual)
    }

    public func merged(with other: ChangeBatch) -> ChangeBatch {
        ChangeBatch(paths: Array(Set(paths).union(other.paths)), firstChangeAt: min(firstChangeAt, other.firstChangeAt),
                    manual: manual || other.manual)
    }
}

/// Waits until saves go quiet before handing over one batch. An atomic save (write a temporary
/// file, rename it over the original) arrives as several events for the same path within
/// milliseconds; they collapse into one entry.
public struct ChangeCoalescer: Sendable {
    public let debounce: TimeInterval
    public private(set) var paths: Set<String> = []
    private var firstAt: Date?
    private var lastAt: Date?

    public init(debounce: TimeInterval) { self.debounce = debounce }

    public var isEmpty: Bool { paths.isEmpty }

    public mutating func record(_ changed: [String], at date: Date) {
        guard !changed.isEmpty else { return }
        paths.formUnion(changed)
        if firstAt == nil { firstAt = date }
        lastAt = date
    }

    /// When the pending changes will have been quiet for the debounce interval.
    public var dueAt: Date? { lastAt.map { $0.addingTimeInterval(debounce) } }

    public mutating func take(at now: Date) -> ChangeBatch? {
        guard let first = firstAt, let due = dueAt, now >= due else { return nil }
        defer { paths = []; firstAt = nil; lastAt = nil }
        return ChangeBatch(paths: Array(paths), firstChangeAt: first)
    }
}

/// At most one build runs and at most one batch waits behind it; later changes merge into the
/// waiting batch, so a burst of saves never queues more than one extra build.
public struct RebuildQueue: Sendable {
    public private(set) var running: ChangeBatch?
    public private(set) var waiting: ChangeBatch?

    public init() {}

    /// Returns the batch to build now, or nil when it was queued behind the running build.
    public mutating func submit(_ batch: ChangeBatch) -> ChangeBatch? {
        if running == nil {
            running = batch
            return batch
        }
        waiting = waiting.map { $0.merged(with: batch) } ?? batch
        return nil
    }

    /// Forgets what waits behind the running build; the next build includes those changes anyway.
    public mutating func dropWaiting() { waiting = nil }

    /// Marks the running build done and returns the next batch to build, if any.
    public mutating func finish() -> ChangeBatch? {
        running = waiting
        waiting = nil
        return running
    }
}
