#if os(macOS)
import CryptoKit
import Foundation
import UILensCore

/// One text file a plan creates, edits or deletes.
public struct FileChange: Hashable, Sendable, Identifiable {
    /// Relative to the project.
    public var path: String
    /// Nil when the file does not exist yet.
    public var before: String?
    /// Nil when the file goes away.
    public var after: String?
    public var id: String { path }

    /// Unified diff that `git apply` accepts. Every change here is one contiguous block, so one hunk
    /// between the common start and end is exact.
    public var diff: String {
        let old = Self.lines(before), new = Self.lines(after)
        var start = 0
        while start < min(old.count, new.count), old[start] == new[start] { start += 1 }
        var tail = 0
        while tail < min(old.count, new.count) - start, old[old.count - 1 - tail] == new[new.count - 1 - tail] { tail += 1 }
        let lead = min(3, start), trail = min(3, tail)
        func range(_ count: Int) -> String {
            let length = count - start - tail + lead + trail
            return "\(length == 0 ? 0 : start - lead + 1),\(length)"
        }
        var out = before == nil ? "new file mode 100644\n" : after == nil ? "deleted file mode 100644\n" : ""
        out = "diff --git a/\(path) b/\(path)\n" + out
        out += "--- \(before == nil ? "/dev/null" : "a/\(path)")\n+++ \(after == nil ? "/dev/null" : "b/\(path)")\n@@ -\(range(old.count)) +\(range(new.count)) @@\n"
        func add(_ mark: String, _ lines: ArraySlice<String>) {
            for line in lines { out += mark + line + (line.hasSuffix("\n") ? "" : "\n\\ No newline at end of file\n") }
        }
        add(" ", old[(start - lead)..<start])
        add("-", old[start..<(old.count - tail)])
        add("+", new[start..<(new.count - tail)])
        add(" ", old[(old.count - tail)..<(old.count - tail + trail)])
        return out
    }

    private static func lines(_ text: String?) -> [String] {
        guard let text, !text.isEmpty else { return [] }
        var lines: [String] = text.split(separator: "\n", omittingEmptySubsequences: false).map { String($0) + "\n" }
        let last = String(lines.removeLast().dropLast())
        if !last.isEmpty { lines.append(last) }
        return lines
    }
}

/// What `uilens init` did, kept in the ignored `.uilens` directory so `--remove` can tell
/// generated files from changed ones.
struct OnboardingRecord: Codable {
    static let path = ".uilens/onboarding.json"
    /// SHA-256 of each file as it was generated.
    var created: [String: String]
    /// Text added to a file that existed before.
    var appended: [String: String]

    static func hash(_ text: String) -> String { SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined() }
    static func load(in root: URL) -> OnboardingRecord? {
        Project.contained(path, in: root).flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
    }
}

/// File changes to look at first and to apply as a whole or not at all.
public struct OnboardingPlan: Sendable {
    public var root: URL
    public var config: ProjectConfig?
    public var changes: [FileChange]
    public var notes: [String]
    /// The SDK to copy into `.uilens`; nil for a removal.
    public var sdk: BundledSDK?
    var isRemoval = false

    /// Nothing in the project's own tree changes.
    public var isEmpty: Bool { changes.isEmpty }
    public var diff: String { changes.map(\.diff).joined(separator: "\n") }

    // MARK: Creating

    /// - Parameter targets: names or IDs of ``PreviewSource``s; may be empty when there is one.
    public static func make(for detection: Detection, targets: [String] = [], platform: ApplePlatform? = nil, name: String? = nil, sdk: BundledSDK?) throws(ProjectError) -> OnboardingPlan {
        let root = detection.root
        let sources = try choose(targets, from: detection)
        let common = [ApplePlatform.macOS, .iOS].filter { p in sources.allSatisfy { $0.platforms.contains(p) } }
        let wanted = platform == .iPadOS ? .iOS : platform
        guard let platform = wanted ?? common.first else {
            throw ProjectError("\(sources.map(\.name).joined(separator: ", ")) share no platform; preview them separately with --target")
        }
        guard common.contains(platform) else {
            throw ProjectError("\(sources.filter { !$0.platforms.contains(platform) }.map(\.name).joined(separator: ", ")) does not support \(platform.rawValue)")
        }
        if case .package(let package) = detection.container, let whole = package.targets.first(where: { ["", ".", "./"].contains($0.path) }) {
            throw ProjectError("The target \(whole.name) covers the whole package directory, so it would compile the files of \(PreviewTemplate.directory)/ too. "
                + "Move its sources to Sources/\(whole.name), or add exclude: [\"\(PreviewTemplate.directory)\"] and a path to the target")
        }

        var template = PreviewTemplate(title: name ?? detection.name, base: PreviewTemplate.identifier(sources.count == 1 ? sources[0].modules.first ?? sources[0].name : detection.name),
                                       sources: sources, platform: platform, root: root)
        let used = detection.usedModules.union(["UILensPreview", "UILensStories"])
        if used.contains(template.product) || used.contains(template.storiesModule) { template.base += "UILens" }

        var files: [(path: String, text: String)], host: HostTarget, watch: [String]
        let packagesOnly = sources.allSatisfy(\.isPackage)
        let packageSources = Set(sources.flatMap { source -> [String] in
            guard case .product(let package) = source.origin else { return [] }
            let below = template.relative(package.directory).dropFirst(3)
            return package.sourceDirectories(of: source.name).map { below.isEmpty ? $0 : "\(below)/\($0)" }
        }).sorted()
        var notes = detection.notes
        if packagesOnly, platform == .macOS {
            files = template.packageFiles
            host = .swiftPM(package: PreviewTemplate.directory, product: template.product)
            watch = packageSources + ["\(PreviewTemplate.directory)/Sources"]
        } else {
            try detection.toolchain.requireXcode()
            files = template.xcodeFiles
            host = .xcode(container: "\(PreviewTemplate.directory)/\(template.product).xcodeproj", scheme: template.product, platform: platform,
                          bundleId: template.bundleId, productName: nil)
            // Xcode does not say which folders a framework is built from.
            watch = packagesOnly ? packageSources + ["\(PreviewTemplate.directory)/App", "\(PreviewTemplate.directory)/Stories"] : ["."]
            for case .framework(let project, _) in sources.map(\.origin) where !Set(["Debug", "Release"]).isSubset(of: project.configurations) {
                notes.append("\(project.url.lastPathComponent) has the configurations \(project.configurations.joined(separator: ", ")); the preview host builds Debug and Release. Add those two if the build cannot find a framework.")
            }
            if platform == .iOS { notes.append("This host runs in the iOS Simulator: pass --simulator <udid> to uilens build and uilens test.") }
        }
        if let sdk { notes.append("The preview target builds against UILens \(sdk.info.version), copied to \(PreviewTemplate.sdkPath)/, which Git ignores.") }
        notes.append("Write stories in \(PreviewTemplate.directory)/ and list them in PreviewStories.swift. UILens finds no views by itself.")

        let config = ProjectConfig(name: template.title, host: host, watch: watch)
        var changes: [FileChange] = []
        if FileManager.default.fileExists(atPath: root.appendingPathComponent(ProjectConfig.fileName).path) {
            return try existing(root: root, sdk: sdk)
        }
        files.append((ProjectConfig.fileName, try encode(config)))
        var conflicts: [String] = []
        for file in files {
            let found = try read(file.path, in: root)
            if found == file.text { continue }
            if found != nil { conflicts.append(file.path) } else { changes.append(FileChange(path: file.path, before: nil, after: file.text)) }
        }
        guard conflicts.isEmpty else {
            throw ProjectError("UILens overwrites nothing, and these files already exist:\n" + conflicts.map { "  \($0)" }.joined(separator: "\n") + "\nMove them away and run uilens init again")
        }
        // First, so that `.uilens` is never in the way of a commit; uilens.json last, because its
        // presence means that everything before it is there.
        if let ignore = try ignoreChange(in: root) { changes.insert(ignore, at: 0) }
        return OnboardingPlan(root: root, config: config, changes: changes, notes: notes, sdk: sdk)
    }

    /// For a directory that has a `uilens.json`: nothing but missing ignore lines.
    public static func existing(root: URL, sdk: BundledSDK?) throws(ProjectError) -> OnboardingPlan {
        let project = try Project.load(root: root)
        let path = switch project.config.host { case .swiftPM(let package, _): package + "/" + SwiftPackage.manifest; case .xcode(let container, _, _, _, _): container }
        guard FileManager.default.fileExists(atPath: try project.resolve(path).path) else {
            throw ProjectError("\(ProjectConfig.fileName) names \(path), which does not exist. Restore it, or delete \(ProjectConfig.fileName) and run uilens init again")
        }
        return OnboardingPlan(root: project.root, config: project.config, changes: try ignoreChange(in: project.root).map { [$0] } ?? [],
                              notes: ["This project is already set up."], sdk: sdk)
    }

    private static func choose(_ targets: [String], from detection: Detection) throws(ProjectError) -> [PreviewSource] {
        let all = detection.sources
        guard !all.isEmpty else {
            let missing = if case .package = detection.container {
                "\(detection.name) has no library product, and another package can import nothing else. Move the views into a library target and add to Package.swift: .library(name: \"…\", targets: [\"…\"])"
            } else {
                "\(detection.name) has no framework target and no local Swift package. A preview host is a program of its own, and the sources of an app target cannot be imported into another program. "
                    + "In Xcode, choose File > New > Package (or File > New > Target > Framework), move the views there, make them public, and link the app with it. Then run uilens init again"
            }
            throw ProjectError(missing)
        }
        guard !targets.isEmpty else {
            guard all.count == 1 else {
                throw ProjectError("Several things can be previewed. Choose one or more:\n" + all.map { "  --target \(HostBuilder.shell([$0.name]))    \($0.kind)" }.joined(separator: "\n"))
            }
            return all
        }
        var chosen: [PreviewSource] = []
        for target in targets {
            let matches = all.filter { $0.id == target || $0.name == target }
            guard let match = matches.first else { throw ProjectError("Nothing named \(target) can be previewed. There is: \(all.map(\.name).joined(separator: ", "))") }
            guard matches.count == 1 else { throw ProjectError("\(target) is ambiguous. Choose:\n" + matches.map { "  --target '\($0.id)'" }.joined(separator: "\n")) }
            if !chosen.contains(match) { chosen.append(match) }
        }
        return chosen
    }

    private static func encode(_ config: ProjectConfig) throws(ProjectError) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do { return String(decoding: try encoder.encode(config), as: UTF8.self) + "\n" } catch { throw ProjectError("\(error)") }
    }

    /// Nil when the file does not exist.
    static func read(_ path: String, in root: URL) throws(ProjectError) -> String? {
        guard let url = Project.contained(path, in: root) else { throw ProjectError("\(path) leads outside \(root.path) through a symbolic link; UILens does not follow it") }
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else { throw ProjectError("\(url.path) is not a readable text file") }
        return text
    }

    private static let ignore = ".gitignore"
    private static let ignoredPaths = ["/.uilens/", "/\(PreviewTemplate.directory)/.build/"]

    private static func ignoreChange(in root: URL) throws(ProjectError) -> FileChange? {
        let before = try read(ignore, in: root)
        let present = Set((before ?? "").split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) })
        let missing = ignoredPaths.filter { path in
            // `/a/b/` is also covered by `a/b`, and by a bare `b` anywhere.
            let bare = path.split(separator: "/").joined(separator: "/"), last = path.split(separator: "/").last.map(String.init) ?? ""
            return present.isDisjoint(with: [path, bare, bare + "/", "/" + bare, last, last + "/"])
        }
        guard !missing.isEmpty else { return nil }
        let start = before.map { $0.isEmpty || $0.hasSuffix("\n") ? $0 : $0 + "\n" } ?? ""
        return FileChange(path: ignore, before: before, after: start + "# UILens: SDK copy and build output\n" + missing.joined(separator: "\n") + "\n")
    }

    // MARK: Removing

    /// Deletes what `uilens init` generated and nobody changed since.
    public static func removal(root: URL) throws(ProjectError) -> OnboardingPlan {
        let root = root.resolvingSymlinksInPath().standardizedFileURL
        guard let record = OnboardingRecord.load(in: root) else {
            throw ProjectError("\(root.path) has no \(OnboardingRecord.path), so UILens cannot tell which files it made. To undo by hand, delete "
                + "\(PreviewTemplate.directory)/, \(ProjectConfig.fileName) and .uilens/, and the UILens lines in .gitignore")
        }
        var plan = OnboardingPlan(root: root, config: nil, changes: [], notes: [], sdk: nil, isRemoval: true)
        for (path, hash) in record.created.sorted(by: { $0.key < $1.key }) {
            // The record is a file in the project, so it may not name anything else for deletion.
            guard path.hasPrefix(PreviewTemplate.directory + "/") || path == ProjectConfig.fileName || path == ignore,
                  !path.split(separator: "/").contains(where: { $0 == ".." }) else { continue }
            guard let text = try read(path, in: root) else { continue }
            if OnboardingRecord.hash(text) == hash { plan.changes.append(FileChange(path: path, before: text, after: nil)) } else { plan.notes.append("Kept \(path): it changed since it was generated") }
        }
        if let added = record.appended[ignore], !added.isEmpty, let text = try read(ignore, in: root), let range = text.range(of: added) {
            plan.changes.append(FileChange(path: ignore, before: text, after: text.replacingCharacters(in: range, with: "")))
        }
        let known = Set(record.created.keys)
        // Relative names from the enumerator itself: /var and /private/var name the same directory.
        for case let file as String in FileManager.default.enumerator(atPath: root.appendingPathComponent(PreviewTemplate.directory).path) ?? .init() {
            let path = "\(PreviewTemplate.directory)/\(file)"
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path, isDirectory: &isDirectory), !isDirectory.boolValue, !known.contains(path) else { continue }
            plan.notes.append("Kept \(path): uilens init did not make it")
        }
        return plan
    }

    // MARK: Applying

    /// Applies every change or none.
    public func apply() throws(ProjectError) { try apply { data, url in try data.write(to: url, options: .withoutOverwriting) } }

    /// - Parameter create: writes a new file; tests make it fail.
    func apply(create: (Data, URL) throws -> Void) throws(ProjectError) {
        let fm = FileManager.default
        for change in changes where try Self.read(change.path, in: root) != change.before {
            throw ProjectError("\(change.path) changed since the plan was made. Run the command again")
        }
        let hadState = fm.fileExists(atPath: root.appendingPathComponent(".uilens").path)
        var undo: [() -> Void] = []
        do {
            if let sdk, try sdk.install(in: root), !hadState { undo.append { try? fm.removeItem(at: root.appendingPathComponent(".uilens")) } }
            for change in changes {
                guard let url = Project.contained(change.path, in: root) else { throw ProjectError("\(change.path) is outside the project") }
                if let after = change.after, change.before == nil {
                    for directory in try Self.createParents(of: url) { undo.append { rmdir(directory.path) } }
                    try create(Data(after.utf8), url)
                    undo.append { try? fm.removeItem(at: url) }
                } else {
                    let original = try Data(contentsOf: url)
                    // Before the write, not after: a write that fails halfway must be undone too.
                    undo.append { try? original.write(to: url) }
                    // Not atomic: replacing the file would lose its permissions.
                    if let after = change.after { try Data(after.utf8).write(to: url) } else { try fm.removeItem(at: url) }
                }
            }
            if isRemoval { removeState() } else if !changes.isEmpty { try record() }
        } catch {
            for step in undo.reversed() { step() }
            throw error as? ProjectError ?? ProjectError("Nothing was changed: \(error.localizedDescription)")
        }
    }

    /// The directories it had to create, outermost first.
    private static func createParents(of url: URL) throws -> [URL] {
        var missing: [URL] = [], directory = url.deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: directory.path) { missing.insert(directory, at: 0); directory.deleteLastPathComponent() }
        for directory in missing { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false) }
        return missing
    }

    private func record() throws {
        var record = OnboardingRecord.load(in: root) ?? OnboardingRecord(created: [:], appended: [:])
        for change in changes {
            guard let after = change.after else { continue }
            if let before = change.before { record.appended[change.path] = String(after.dropFirst(before.count)) } else { record.created[change.path] = OnboardingRecord.hash(after) }
        }
        guard let url = Project.contained(OnboardingRecord.path, in: root) else { throw ProjectError("\(OnboardingRecord.path) is outside the project") }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(record).write(to: url, options: .atomic)
    }

    /// UILens's own state: the SDK copy, the record, the build output. Directories go only when empty.
    private func removeState() {
        let fm = FileManager.default
        for path in [".uilens/sdk", ".uilens/artifacts", ".uilens/captures", OnboardingRecord.path] {
            guard let url = Project.contained(path, in: root), url.path == root.appendingPathComponent(path).path else { continue }
            try? fm.removeItem(at: url)
        }
        try? fm.removeItem(at: HostBuilder.buildDirectory(of: root))
        let preview = root.appendingPathComponent(PreviewTemplate.directory)
        let below = (fm.enumerator(at: preview, includingPropertiesForKeys: nil)?.allObjects as? [URL]) ?? []
        // Deepest first; rmdir refuses a directory that still holds something.
        for url in below.sorted(by: { $0.path.count > $1.path.count }) + [preview, root.appendingPathComponent(".uilens")] { rmdir(url.path) }
    }
}
#endif
