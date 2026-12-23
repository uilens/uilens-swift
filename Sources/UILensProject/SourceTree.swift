#if os(macOS)
import CryptoKit
import Foundation
import UILensWatch

/// Files a build reads, without build output, tool state and VCS data.
enum SourceTree {
    /// A tree larger than this is not fingerprinted; the build system then decides what is stale.
    static let limit = 100_000

    /// Regular files at or below `url`, sorted by path. Nil when there are more than ``limit``.
    static func files(in url: URL) -> [URL]? {
        let ignored = PathFilter(roots: []).ignoredComponents
        guard let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey], options: [.skipsHiddenFiles]) else { return [] }
        // An enumerator of a plain file yields nothing.
        if (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { return [url] }
        var files: [URL] = []
        for case let file as URL in walker {
            if ignored.contains(file.lastPathComponent) { walker.skipDescendants(); continue }
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            guard files.count < limit else { return nil }
            files.append(file)
        }
        return files.sorted { $0.path < $1.path }
    }

    /// Changes when a file below one of `roots` is added, removed, renamed or saved. Uses size and
    /// modification time, as the build systems do.
    static func fingerprint(_ roots: [URL]) -> String? {
        var hasher = SHA256()
        for root in roots {
            guard let files = files(in: root) else { return nil }
            hasher.update(data: Data("\(root.path)\0".utf8))
            for file in files {
                var info = stat()
                guard lstat(file.path, &info) == 0 else { return nil }
                hasher.update(data: Data("\(file.path)\0\(info.st_size)\0\(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)\0".utf8))
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func contentHash(_ files: [URL]) -> String {
        var hasher = SHA256()
        for file in files {
            hasher.update(data: Data("\(file.path)\0".utf8))
            hasher.update(data: (try? Data(contentsOf: file)) ?? Data("missing".utf8))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
#endif
