#if os(macOS)
import Foundation
import UILensCore
import UILensProject
import UILensTestProbe
import UILensWatch

let usage = """
Usage:
  uilens init [dir] [--yes | --dry-run] [--target <name>] [--platform macOS|iOS] [--name <title>] [--container <App.xcodeproj>] [--resolve]
      Finds the Swift package or Xcode project in the directory and shows, as a diff, the files of a
      separate development-only preview target. Writes them after a yes. Overwrites nothing.
      --target names a library product or framework to preview; repeat for more.
  uilens init [dir] --remove [--yes | --dry-run]
      Deletes what init made, except files that changed since.
  uilens open [dir]
      Opens the project in UILens Desktop.
  uilens build [dir] [--release] [--clean] [--simulator <udid>] [--jobs <n>] [--resolve]
      Builds only the preview host, or nothing when nothing changed. --clean starts from nothing;
      --resolve allows downloading the packages the project depends on.
  uilens doctor [dir]
      Checks the tools, the SDK and the project, and says how to fix what is wrong.
  uilens profile [options]
      Measures stories in the preview host.

  uilens watch --package <dir> --product <name> [options]
      Rebuilds a SwiftPM catalog executable and relaunches it on macOS.
  uilens watch --project <App.xcodeproj> --scheme <name> --simulator <udid> --bundle-id <id> --title <catalog title> [options]
      Rebuilds an iOS catalog app and relaunches it on a booted simulator.

Options:
  --root <dir>        A directory to watch; repeat for more. Default: the package or project directory.
  --state-dir <dir>   Where the macOS host keeps manager.json, status.json and timings.jsonl. Default: .uilens
  --debounce <ms>     Quiet time after the last save before building. Default: 300
  --host-arg <arg>    Passed to the host on every launch; repeat for more (e.g. --host-arg --select --host-arg <id>).
  --app-name <name>   The built .app's name when it differs from the scheme.
  --goldens <dir>     Golden images, for captures compared on the Mac (iOS). Default: <project dir>/Goldens
  --test-simulator <udid>  Where the Tests panel's iOS tests run. Default: a simulator of the same model
                      and OS named "<name> (UILens tests)", made on first use, so the catalog stays open.

  uilens watch also serves the catalog's Tests panel: it runs what the panel asks through the probe.

  uilens test [dir] [test options]
      The tests of the preview target that uilens.json names. An iOS one needs --simulator <udid>.
  uilens test --package <dir> [test options]
  uilens test --project <App.xcodeproj> --scheme <name> --simulator <udid> [test options]
      Runs tests once through the probe and prints the results; the exit status says if any failed.

Test options:
  --only <id>         Run this test or group only; repeat for more.
  --story <id>        Run the tests that name this story with .stories(...).
  --record            Write goldens instead of comparing. Nothing else ever writes one.
  --list              Print the tests found and run nothing.
  --events <file>     Also write every TestEvent as one JSON line.
  --artifacts <dir>   Expected, actual and diff images. Default: .uilens/artifacts
  --goldens <dir>     As above.

  uilens profile --story <id> --output <report.json> [options]
      Measures one story in the project's preview host; see uilens profile --help.
"""

/// Flags that take no value.
let switches: Set<String> = ["record", "list", "yes", "dry-run", "remove", "release", "clean", "resolve"]

struct Options {
    var values: [String: [String]] = [:]
    /// The project directory, for commands that take one.
    var directory: String?
    /// - Parameter known: flags the command understands; nil accepts any.
    init(_ arguments: ArraySlice<String>, directory takesDirectory: Bool = false, known: Set<String>? = nil) throws {
        var iterator = arguments.makeIterator()
        while let flag = iterator.next() {
            let key = String(flag.dropFirst(2))
            if takesDirectory, directory == nil, !flag.hasPrefix("-") { directory = flag; continue }
            if let known, !flag.hasPrefix("--") || !known.contains(key) { throw WatchError("Unknown argument \(flag)\n\n\(usage)") }
            if flag.hasPrefix("--"), switches.contains(key) { values[key, default: []].append("1"); continue }
            guard flag.hasPrefix("--"), let value = iterator.next() else { throw WatchError("Expected --flag value, got \(flag)\n\n\(usage)") }
            values[key, default: []].append(value)
        }
    }
    func one(_ key: String) -> String? { values[key]?.last }
    func all(_ key: String) -> [String] { values[key] ?? [] }
    func flag(_ key: String) -> Bool { values[key] != nil }
}

func absolute(_ path: String) -> URL {
    URL(fileURLWithPath: path, relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath)).standardizedFileURL
}

let log: @Sendable (String) -> Void = { line in
    let stamp = Date().formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute().second())
    print("[\(stamp)] \(line)")
    fflush(stdout)
}

/// The tests next to the catalog: the package's own, or the app scheme's test action.
/// - Parameter companion: in `uilens watch` the catalog lives on `--simulator`, so tests run on a
///   companion simulator unless `--test-simulator` names one.
func makeTestSource(_ o: Options, companion: Bool = false) throws -> (any TestSource, URL) {
    if let package = o.one("package") {
        let url = absolute(package)
        return (SwiftPMTests(package: url), url)
    }
    if let project = o.one("project"), let scheme = o.one("scheme"), let simulator = o.one("simulator") {
        let url = absolute(project)
        let derived = absolute(o.one("state-dir") ?? ".uilens").appendingPathComponent("DerivedData")
        let tests = o.one("test-simulator")
        return (XcodeTests(project: url, scheme: scheme, simulator: tests ?? simulator, derivedData: derived,
                           companion: companion && tests == nil), url.deletingLastPathComponent())
    }
    throw WatchError(usage)
}

func runOptions(_ o: Options, goldens: URL, artifacts: URL = absolute(".uilens/artifacts")) -> RunOptions {
    RunOptions(record: o.flag("record"), goldens: o.one("goldens").map(absolute) ?? goldens, artifacts: o.one("artifacts").map(absolute) ?? artifacts)
}

func makeWatcher(_ o: Options, gate: BuildGate) throws -> (ReloadWatcher, [String]) {
    let debounce = (o.one("debounce").flatMap(Double.init) ?? 300) / 1000
    let hostArguments = o.all("host-arg")
    if let package = o.one("package"), let product = o.one("product") {
        let builder = SwiftPMBuilder(package: absolute(package), product: product)
        let state = absolute(o.one("state-dir") ?? ".uilens")
        let host = MacProcessHost(executable: { try await builder.executable() }, stateDirectory: state, extraArguments: hostArguments)
        let roots = o.all("root").map { absolute($0).path }
        let watched = roots.isEmpty ? [builder.package.path] : roots
        log("Watching \(watched.joined(separator: ", ")); state in \(state.path)")
        return (ReloadWatcher(filter: PathFilter(roots: watched), builder: GatedBuilder(builder, gate: gate), host: host, debounce: debounce, log: log), watched)
    }
    if let project = o.one("project"), let scheme = o.one("scheme"), let simulator = o.one("simulator"),
       let bundleID = o.one("bundle-id"), let title = o.one("title") {
        let projectURL = absolute(project)
        let derived = absolute(o.one("state-dir") ?? ".uilens").appendingPathComponent("DerivedData")
        let builder = XcodeBuilder(project: projectURL, scheme: scheme, simulator: simulator, derivedData: derived)
        let host = SimulatorHost(device: simulator, bundleID: bundleID, app: builder.app(named: o.one("app-name")), title: title, extraArguments: hostArguments)
        let roots = o.all("root").map { absolute($0).path }
        let watched = roots.isEmpty ? [projectURL.deletingLastPathComponent().path] : roots
        log("Watching \(watched.joined(separator: ", ")); simulator \(simulator)")
        return (ReloadWatcher(filter: PathFilter(roots: watched), builder: GatedBuilder(builder, gate: gate), host: host, debounce: debounce, log: log), watched)
    }
    throw WatchError(usage)
}

/// The tests `uilens.json` names, with that project's goldens and artifacts.
func projectTests(_ o: Options) throws -> (any TestSource, RunOptions) {
    let project = try Project.load(root: absolute(o.directory ?? "."))
    let builder = UILensProject.HostBuilder(project: project)
    let source: any TestSource, directory: URL
    switch project.config.host {
    case .swiftPM(let path, _):
        let package = try project.resolve(path)
        var tests = SwiftPMTests(package: package)
        // A directory of its own: SwiftPM locks one, and a test run must not hold up a host build.
        tests.options = ["--scratch-path", builder.buildDirectory.appendingPathComponent("tests").path]
        (source, directory) = (tests, package)
    case .xcode(let path, let scheme, let platform, _, _):
        let container = try project.resolve(path), derived = builder.buildDirectory.appendingPathComponent("DerivedData")
        directory = container.deletingLastPathComponent()
        if platform == .macOS {
            source = XcodeTests(macProject: container, scheme: scheme, derivedData: derived)
        } else {
            guard let simulator = o.one("test-simulator") ?? o.one("simulator") else { throw WatchError("The tests of \(project.config.name) run in the iOS Simulator. Pass --simulator <udid>") }
            source = XcodeTests(project: container, scheme: scheme, simulator: simulator, derivedData: derived)
        }
    }
    let goldens = try project.config.goldens.map { try project.resolve($0) } ?? directory.appendingPathComponent("Goldens")
    return (source, runOptions(o, goldens: goldens, artifacts: project.root.appendingPathComponent(".uilens/artifacts")))
}

let arguments = CommandLine.arguments.dropFirst()
switch arguments.first {
case "watch": watch(arguments.dropFirst())
case "test": test(arguments.dropFirst())
case "init", "open", "build", "doctor": projectCommand(arguments.first!, arguments.dropFirst())
case "profile": profileCommand(arguments.dropFirst())
default:
    print(usage)
    exit(arguments.isEmpty || arguments.first == "--help" ? 0 : 64)
}

func watch(_ arguments: ArraySlice<String>) {
    do {
        let options = try Options(arguments)
        let gate = BuildGate()
        let (watcher, roots) = try makeWatcher(options, gate: gate)
        let (source, projectDirectory) = try makeTestSource(options, companion: true)
        let server = TestServer(source: source, options: runOptions(options, goldens: projectDirectory.appendingPathComponent("Goldens")), gate: gate,
                                directory: { await watcher.currentStateDirectory() }, generation: { await watcher.generation },
                                log: { log("Tests: \($0)") })
        let events = FileEventSource.forwarding(roots, to: watcher)
        // Ctrl-C stops the host too, so no orphaned catalog window outlives the watcher.
        signal(SIGINT, SIG_IGN)
        signal(SIGTERM, SIG_IGN)
        var sources: [DispatchSourceSignal] = []
        for number in [SIGINT, SIGTERM] {
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler {
                events.stop()
                Task { await server.stop(); await watcher.stop(); exit(0) }
            }
            source.resume()
            sources.append(source)
        }
        Task {
            await watcher.start()
            do { try events.start() } catch { print(error); exit(1) }
            await server.start()
        }
        // RunLoop rather than dispatchMain(): after dispatchMain the main queue is served off the main
        // thread, which breaks the main-actor isolation of these top-level handlers.
        withExtendedLifetime(sources) { while true { RunLoop.main.run() } }
    } catch {
        FileHandle.standardError.write(Data("\(error)\n".utf8))
        exit(64)
    }
}

func test(_ arguments: ArraySlice<String>) {
    do {
        let options = try Options(arguments, directory: true)
        let source: any TestSource, run: RunOptions
        if options.one("package") == nil, options.one("project") == nil {
            (source, run) = try projectTests(options)
        } else {
            let (named, directory) = try makeTestSource(options)
            (source, run) = (named, runOptions(options, goldens: directory.appendingPathComponent("Goldens")))
        }
        let events = options.one("events").map { absolute($0) }
        Task {
            let code = await TestCommand(source: source, options: run, events: events, list: options.flag("list"),
                                         only: options.all("only").map(TestId.init), story: options.one("story")).run()
            exit(code)
        }
        withExtendedLifetime(source) { while true { RunLoop.main.run() } }
    } catch {
        FileHandle.standardError.write(Data("\(error)\n".utf8))
        exit(64)
    }
}
#else
print("uilens runs on macOS")
#endif
