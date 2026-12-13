#if os(macOS)
import CoreServices
import Foundation

/// File-level FSEvents for a set of directories. Paths arrive unfiltered; `PathFilter` decides.
public final class FileEventSource: @unchecked Sendable {
    private let paths: [String]
    private let latency: TimeInterval
    private let handler: @Sendable ([String]) -> Void
    private let queue = DispatchQueue(label: "uilens.fsevents")
    private var stream: FSEventStreamRef?

    public init(paths: [String], latency: TimeInterval = 0.05, handler: @escaping @Sendable ([String]) -> Void) {
        (self.paths, self.latency, self.handler) = (paths, latency, handler)
    }

    public func start() throws {
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, eventPaths, _, _ in
            guard let info else { return }
            let source = Unmanaged<FileEventSource>.fromOpaque(info).takeUnretainedValue()
            // With kFSEventStreamCreateFlagUseCFTypes the paths come as a CFArray of CFString.
            let array = unsafeBitCast(eventPaths, to: NSArray.self)
            source.handler((0..<count).compactMap { array[$0] as? String })
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
        guard let stream = FSEventStreamCreate(nil, callback, &context, paths as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, flags) else {
            throw WatchError("Cannot watch \(paths.joined(separator: ", "))")
        }
        FSEventStreamSetDispatchQueue(stream, queue)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            throw WatchError("Cannot start watching \(paths.joined(separator: ", "))")
        }
        self.stream = stream
    }

    public func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    deinit { stop() }

    /// Feeds raw events to a watcher. Built here, outside any actor, so the handler stays
    /// nonisolated: FSEvents calls it on its own queue.
    public static func forwarding(_ paths: [String], to watcher: ReloadWatcher) -> FileEventSource {
        FileEventSource(paths: paths) { changed in Task { await watcher.filesChanged(changed) } }
    }
}
#endif
