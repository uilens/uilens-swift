#if os(macOS)
import Foundation
import UILensCore
import UILensProject
import UILensWatch

/// `init`, `open`, `build` and `doctor`: the commands that read or create `uilens.json`.
func projectCommand(_ name: String, _ arguments: ArraySlice<String>) {
    let known: Set<String> = switch name {
    case "init": ["yes", "dry-run", "target", "platform", "name", "container", "resolve", "remove"]
    case "build": ["release", "clean", "simulator", "jobs", "resolve"]
    default: []
    }
    do {
        let options = try Options(arguments, directory: true, known: known)
        let root = absolute(options.directory ?? ".")
        runCommand {
            switch name {
            case "init": try await initialize(root, options)
            case "build": try await build(root, options)
            case "open": try await openDesktop(root)
            default: await doctor(root)
            }
        }
    } catch { complain("\(error)"); exit(64) }
}

/// Runs to the exit status. Ctrl-C cancels the work, which stops the compiler with it.
func runCommand(_ work: @escaping @Sendable () async throws -> Int32) -> Never {
    let task = Task {
        let code: Int32
        do { code = try await work() } catch { complain("\(error)"); code = 1 }
        exit(Task.isCancelled ? 130 : code)
    }
    let sources = [SIGINT, SIGTERM].map { number in
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
        source.setEventHandler { task.cancel() }
        source.resume()
        return source
    }
    // Inside the loop, so the signal sources live as long as it does.
    while true { withExtendedLifetime(sources) { RunLoop.main.run() } }
}

private func complain(_ text: String) { FileHandle.standardError.write(Data((text + "\n").utf8)) }

private func initialize(_ root: URL, _ o: Options) async throws -> Int32 {
    let plan: OnboardingPlan
    if o.flag("remove") {
        plan = try .removal(root: root)
    } else {
        let sdk = try BundledSDK.locate()
        if FileManager.default.fileExists(atPath: root.appendingPathComponent(ProjectConfig.fileName).path) {
            plan = try .existing(root: root, sdk: sdk)
        } else {
            let detection = try await ProjectDetector(root: root, container: o.one("container"), allowsDownloads: o.flag("resolve")).detect()
            for line in detection.summary { print(line) }
            print("")
            var platform: ApplePlatform?
            if let named = o.one("platform") {
                guard let known = ApplePlatform(rawValue: named) else { throw ProjectError("--platform is macOS or iOS, not \(named)") }
                platform = known
            }
            plan = try .make(for: detection, targets: o.all("target"), platform: platform, name: o.one("name"), sdk: sdk)
        }
    }
    if !plan.isEmpty { print(plan.diff) }
    for note in plan.notes { print("• \(note)") }
    if o.flag("dry-run") { print("\nDry run: nothing was written."); return 0 }
    // A removal without changed files may still have the SDK copy and build output to delete.
    if plan.isEmpty, !o.flag("remove") {
        try plan.apply()
        print("Nothing to change.")
        return 0
    }
    if !o.flag("yes") {
        guard isatty(STDIN_FILENO) == 1 else { complain("\nNothing was written. Run again with --yes to apply this."); return 1 }
        try Task.checkCancellation()
        print("\nApply this? [y/N] ", terminator: "")
        fflush(stdout)
        // Reading a line cannot be cancelled. Nothing is written yet, so Ctrl-C may just end this.
        for number in [SIGINT, SIGTERM] { signal(number, SIG_DFL) }
        guard ["y", "yes"].contains((readLine() ?? "").trimmingCharacters(in: .whitespaces).lowercased()) else { print("Nothing was written."); return 1 }
        for number in [SIGINT, SIGTERM] { signal(number, SIG_IGN) }
    }
    try Task.checkCancellation()
    try plan.apply()
    print(o.flag("remove") ? "\nRemoved." : "\nDone. Next: uilens build, then uilens open")
    return 0
}

private func build(_ root: URL, _ o: Options) async throws -> Int32 {
    var builder = UILensProject.HostBuilder(project: try Project.load(root: root), simulator: o.one("simulator"))
    builder.resolves = o.flag("resolve")
    if let text = o.one("jobs") {
        guard let jobs = Int(text), (1...256).contains(jobs) else { throw ProjectError("--jobs is a number from 1 to 256, not \(text)") }
        builder.jobs = jobs
    }
    if o.flag("clean") { try builder.clean() }
    let started = ContinuousClock.now
    let outcome = await builder.build(configuration: o.flag("release") ? .optimized : .debug) { print($0); fflush(stdout) }
    if !outcome.command.isEmpty { print("Command: \(outcome.command)") }
    guard let artifact = outcome.artifact else {
        print("")
        for d in outcome.diagnostics { complain("\(d.file):\(d.line):\(d.column): error: \(d.message)") }
        if outcome.diagnostics.isEmpty { complain(outcome.command.isEmpty ? outcome.result.output : DiagnosticParser.summary(of: outcome.result.output)) }
        complain("The preview host was not built.")
        return 1
    }
    let path = switch artifact { case .executable(let url), .macApp(let url), .simulatorApp(let url, _, _): url.path }
    let seconds = started.duration(to: .now).formatted(.units(allowed: [.seconds], fractionalPart: .show(length: 1)))
    print("\(outcome.reused ? "Up to date" : "Built"), \(seconds): \(path)")
    return 0
}

private func openDesktop(_ root: URL) async throws -> Int32 {
    let project = try Project.load(root: root)
    guard let executable = Bundle.main.executableURL?.resolvingSymlinksInPath() else { throw ProjectError("Cannot find UILens Desktop") }
    let directory = executable.deletingLastPathComponent()
    // UILens.app/Contents/Helpers/uilens
    let app = directory.deletingLastPathComponent().deletingLastPathComponent()
    if app.pathExtension == "app" {
        // A running desktop gets the folder as a document, a new one gets the arguments as well:
        // `open` passes those only to a program it starts.
        // It would not inherit the environment either.
        let state = ProcessInfo.processInfo.environment["UILENS_STATE_DIR"].flatMap { $0.isEmpty ? nil : ["--env", "UILENS_STATE_DIR=\(absolute($0).path)"] } ?? []
        let result = await Command.run(["/usr/bin/open", "-a", app.path] + state + [project.root.path, "--args", "--project", project.root.path])
        guard result.succeeded else { throw ProjectError("Cannot open \(app.path): \(result.output)") }
        return 0
    }
    let built = directory.appendingPathComponent("UILensApp")
    guard FileManager.default.isExecutableFile(atPath: built.path) else {
        throw ProjectError("There is no UILens Desktop next to \(executable.path). In a source checkout, run: swift build --product UILensApp")
    }
    let process = Process()
    process.executableURL = built
    process.arguments = ["--project", project.root.path]
    try process.run()
    print("Started \(built.path) (process \(process.processIdentifier))")
    return 0
}

private func doctor(_ root: URL) async -> Int32 {
    let checks = await Doctor.check(root)
    for check in checks {
        print("\(check.state.glyph) \(check.title): \(check.detail)")
        if let fix = check.fix { print("    \(fix)") }
    }
    return checks.contains { $0.state == .failed } ? 1 : 0
}
#endif
