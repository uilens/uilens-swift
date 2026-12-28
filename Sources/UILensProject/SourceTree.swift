#if os(macOS)
import CryptoKit
import Foundation
import UILensWatch

/// Files a build reads, without build output, tool state and VCS data.
enum SourceTree {
    /// A tree larger than this is not fingerprinted; the build system then decides what is stale.
    static let limit = 100_000

    /// Regular files at or below `url`, sorted by path. Nil when there are more than ``limit``.
    /// Follows symbolic links, because the compilers do.
    static func files(in url: URL) -> [URL]? { walk(in: url)?.files }

    private struct Tree {
        var files: [URL]
        var links: [URL]
    }

    private static func walk(in url: URL) -> Tree? {
        let ignored = PathFilter(roots: []).ignoredComponents
        var files: [URL] = [], links: [URL] = [], pending = [url], seen: Set<String> = []
        while let next = pending.popLast() {
            var info = stat()
            guard stat(next.path, &info) == 0 else { continue }
            // An enumerator of a plain file yields nothing.
            if info.st_mode & S_IFMT == S_IFREG { files.append(next); continue }
            // Links may form a circle.
            guard seen.insert(Project.realPath(next.path) ?? next.path).inserted,
                  let walker = FileManager.default.enumerator(at: next, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]) else { continue }
            for case let file as URL in walker {
                if ignored.contains(file.lastPathComponent) { walker.skipDescendants(); continue }
                let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                if values?.isSymbolicLink == true {
                    links.append(file)
                    let target = file.resolvingSymlinksInPath()
                    // The link itself for a file: its place in the tree is what the compiler sees.
                    pending.append((try? target.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true ? file : target)
                } else if values?.isRegularFile == true { files.append(file) }
                guard files.count + links.count + pending.count <= limit else { return nil }
            }
        }
        return Tree(files: files.sorted { $0.path < $1.path }, links: links.sorted { $0.path < $1.path })
    }

    /// Changes when a file below one of `roots` is added, removed, renamed or saved. Uses size and
    /// modification time, as the build systems do.
    static func fingerprint(_ roots: [URL]) -> String? {
        var hasher = SHA256()
        for root in roots {
            guard let tree = walk(in: root) else { return nil }
            hasher.update(data: Data("\(root.path)\0".utf8))
            // A directory alias is part of the input path even if its target was already visited.
            for link in tree.links {
                guard let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path) else { return nil }
                hasher.update(data: Data("link\0\(link.path)\0\(destination)\0".utf8))
            }
            for file in tree.files {
                var info = stat()
                guard stat(file.path, &info) == 0 else { return nil }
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
