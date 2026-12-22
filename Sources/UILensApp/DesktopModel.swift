#if os(macOS)
import Foundation
import Observation
import UILensCore
import UILensManager
import UILensProject
import UILensProtocol

/// What the application was started with. The state directory, the story and the snapshot are the
/// catalog's options; the rest is the desktop's.
struct DesktopOptions {
    /// Holds the project list and `projects/<id>/` with everything a project keeps.
    var stateRoot: URL
    var project: URL?
    /// A built preview host to use instead of building one, for scripts and tests.
    var host: URL?
    var simulator: String?
    var select: StoryId?
    var snapshot: URL?

    init(_ arguments: [String] = CommandLine.arguments) {
        func value(_ flag: String) -> String? {
            guard let i = arguments.firstIndex(of: flag), i + 1 < arguments.count else { return nil }
            return arguments[i + 1]
        }
        let launch = LaunchOptions.parse(arguments, appName: "Desktop")
        // Without an explicit directory the options name one per catalog; the desktop has many.
        let isMoved = arguments.contains("--state-dir") || ProcessInfo.processInfo.environment["UILENS_STATE_DIR"]?.isEmpty == false
        stateRoot = (isMoved ? launch.stateDirectory : launch.stateDirectory.deletingLastPathComponent()).standardizedFileURL
        (select, snapshot, simulator) = (launch.select, launch.snapshot, value("--simulator"))
        project = value("--project").map { URL(fileURLWithPath: $0) }
        host = value("--host").map { URL(fileURLWithPath: $0) }
    }
}

/// The projects the person added, which one is in front, and the sessions of those that were shown.
@MainActor
@Observable
final class DesktopModel {
    struct Entry: Identifiable, Hashable, Codable {
        var path: String
        var name: String
        var simulator: String?
        /// Nil means debug.
        var configuration: HostProcess.Configuration?
        var root: URL { URL(fileURLWithPath: path) }
        var id: String { Project.id(for: root) }
    }
    private struct Saved: Codable { var projects: [Entry]; var selected: String? }

    let options: DesktopOptions
    private(set) var projects: [Entry] = []
    private(set) var selected: String?
    /// A project is built only once it is shown; after that it stays connected.
    private(set) var sessions: [String: ProjectSession] = [:]
    var problem: String?
    var isConnecting = false
    /// The folder the connect sheet starts with; nil lets the person choose.
    private(set) var folderToConnect: URL?
    var isChoosing = false

    @ObservationIgnored private let tools: ProjectSession.Tools
    private var file: URL { options.stateRoot.appendingPathComponent("projects.json") }

    var current: ProjectSession? { selected.flatMap { sessions[$0] } }

    init(options: DesktopOptions, tools: ProjectSession.Tools = .init()) {
        (self.options, self.tools) = (options, tools)
        if let data = try? Data(contentsOf: file) {
            do {
                let saved = try JSONDecoder().decode(Saved.self, from: data)
                var seen: Set<String> = []
                projects = saved.projects.filter { seen.insert($0.id).inserted }
                if options.project == nil, let last = projects.first(where: { $0.id == saved.selected }) { show(last) }
            } catch { problem = "The project list \(file.path) is not readable: \(error)" }
        }
        if let project = options.project { open(project) }
    }

    /// Adds the project in a folder, or brings the known one to the front.
    func open(_ folder: URL) {
        // `uilens.json` itself is a natural thing to drop or double-click, too.
        let root = folder.lastPathComponent == ProjectConfig.fileName ? folder.deletingLastPathComponent() : folder
        if folder == root, Self.isUnconnected(root) { return connect(root) }
        do throws(ProjectError) {
            let project = try Project.load(root: root)
            var entry = projects.first { $0.id == project.id } ?? Entry(path: project.root.path, name: project.config.name)
            entry.name = project.config.name
            if let index = projects.firstIndex(where: { $0.id == entry.id }) { projects[index] = entry } else { projects.append(entry) }
            show(entry)
        } catch { problem = error.message }
    }

    /// Shows what connecting the folder would write. Nothing is written before the person agrees.
    func connect(_ folder: URL) { (folderToConnect, isConnecting) = (folder, true) }
    func connectEnded() { folderToConnect = nil }

    private static func isUnconnected(_ root: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory) && isDirectory.boolValue
            && !FileManager.default.fileExists(atPath: root.appendingPathComponent(ProjectConfig.fileName).path)
    }

    func show(_ entry: Entry) {
        do throws(ProjectError) {
            if sessions[entry.id] == nil {
                let project = try Project.load(root: entry.root)
                let isFirst = project.root == options.project?.resolvingSymlinksInPath().standardizedFileURL
                let session = ProjectSession(project: project, stateRoot: options.stateRoot, select: isFirst ? options.select : nil,
                                             simulator: options.simulator ?? entry.simulator, configuration: entry.configuration ?? .debug, tools: tools)
                sessions[entry.id] = session
                session.start()
            }
            selected = entry.id
            save()
        } catch { problem = error.message }
    }

    /// Takes the project off the list and stops its host. Nothing in the project is touched, and its
    /// state stays in case it comes back.
    func remove(_ entry: Entry) {
        projects.removeAll { $0.id == entry.id }
        if selected == entry.id { selected = nil }
        if let session = sessions.removeValue(forKey: entry.id) { Task { await session.stop() } }
        if selected == nil, let next = projects.first { show(next) } else { save() }
    }

    func setSimulator(_ udid: String, for entry: Entry) {
        guard let index = projects.firstIndex(where: { $0.id == entry.id }) else { return }
        projects[index].simulator = udid
        sessions[entry.id]?.simulator = udid
        save()
    }

    func setConfiguration(_ configuration: HostProcess.Configuration, for entry: Entry) {
        guard let index = projects.firstIndex(where: { $0.id == entry.id }) else { return }
        projects[index].configuration = configuration
        sessions[entry.id]?.configuration = configuration
        save()
    }

    func stop() async {
        await withTaskGroup(of: Void.self) { group in for session in sessions.values { group.addTask { await session.stop() } } }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: options.stateRoot, withIntermediateDirectories: true)
            try JSONEncoder().encode(Saved(projects: projects, selected: selected)).write(to: file, options: .atomic)
        } catch { problem = "The project list was not saved: \(error.localizedDescription)" }
    }
}
#endif
