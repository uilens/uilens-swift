import Foundation
import UILensCore
import UILensProtocol

/// What `uilens profile` was asked to do.
public struct ProfileArguments: Hashable, Sendable {
    public static let usage = """
    Usage:
      uilens profile --story <id> --output <report.json> [options]
          Builds the project's preview host, profiles one story in it and writes the raw samples.

    Options:
      --project-dir <dir>  Directory with uilens.json. Default: the current directory
      --scenario <what>    mount, observe:<ms>, interaction:<name> or arg-change:<arg>=<value>,<value>. Default: mount
      --arg <name=value>   Overrides one arg of the story; repeat for more.
      --warmup <n>         Iterations kept in the report but left out of the summary. Default: 3
      --repeat <n>         Measured iterations. Default: 20
      --timeout <ms>       Limit for the whole run. Default: 60000
      --label <text>       A name for this run in the report.
      --csv <path>         Also write one row per raw sample.
      --compare <report>   Print the change from an earlier report.
      --budget <file>      Fail when a budget for this story is exceeded or cannot be checked. Nothing else fails on a time.
      --release            Build the host optimized. A debug build is slower than what users run.
      --simulator <udid>   Where an iOS host is built for and launched.

    Exit status: 0 done, 1 budget exceeded or run failed, 64 wrong usage, 130 cancelled.
    Ctrl-C stops the run and still writes what was measured, marked cancelled.
    """

    public var story: StoryId
    public var projectDirectory = "."
    public var scenario = "mount"
    public var args: [String] = []
    public var warmup = 3
    public var iterations = 20
    public var timeoutMillis = 60_000
    public var label = ""
    public var output: String
    public var csv: String?
    public var compare: String?
    public var budget: String?
    public var release = false
    public var simulator: String?

    public init(_ arguments: [String]) throws(ProfileFileError) {
        var values: [String: String] = [:], args: [String] = []
        var iterator = arguments.makeIterator()
        while let flag = iterator.next() {
            if flag == "--release" { release = true; continue }
            guard ["--story", "--project-dir", "--scenario", "--arg", "--warmup", "--repeat", "--timeout", "--label", "--output", "--csv",
                   "--compare", "--budget", "--simulator"].contains(flag) else { throw ProfileFileError("Unknown option \(flag)") }
            guard let value = iterator.next() else { throw ProfileFileError("\(flag) needs a value") }
            if flag == "--arg" { args.append(value) } else { values[flag] = value }
        }
        func number(_ flag: String, default value: Int) throws(ProfileFileError) -> Int {
            guard let text = values[flag] else { return value }
            guard let number = Int(text) else { throw ProfileFileError("\(flag) needs a whole number, not \"\(text)\"") }
            return number
        }
        guard let story = values["--story"] else { throw ProfileFileError("--story is missing") }
        guard let output = values["--output"] else { throw ProfileFileError("--output is missing") }
        do { self.story = try StoryId(story) } catch { throw ProfileFileError("--story: \(error)") }
        (self.output, self.args) = (output, args)
        projectDirectory = values["--project-dir"] ?? projectDirectory
        scenario = values["--scenario"] ?? scenario
        warmup = try number("--warmup", default: warmup)
        iterations = try number("--repeat", default: iterations)
        timeoutMillis = try number("--timeout", default: timeoutMillis)
        label = values["--label"] ?? label
        (csv, compare, budget, simulator) = (values["--csv"], values["--compare"], values["--budget"], values["--simulator"])
        // The counts now, before a build that may take minutes; the rest once the catalog is known.
        if let problem = ProfileRequest(selection: Selection(story: self.story), warmup: warmup, iterations: iterations, timeoutMillis: timeoutMillis).problem {
            throw ProfileFileError(problem)
        }
    }
}

/// `uilens profile` without building and launching, so a test can run it on a fake channel.
public struct ProfileJob: Sendable {
    public enum Exit {
        public static let done: Int32 = 0, failed: Int32 = 1, usage: Int32 = 64, cancelled: Int32 = 130
    }

    let arguments: ProfileArguments
    let budgets: ProfileBudgets?
    let baseline: ProfileReport?
    let output: URL, csv: URL?
    let catalogTimeout: Duration
    let grace: Duration
    let print: @Sendable (String) -> Void
    /// For what a script that reads the results must not take for one.
    let warn: @Sendable (String) -> Void

    /// Reads the budget and the baseline and checks the output directories, so a mistake shows
    /// before anything is built.
    public init(_ arguments: ProfileArguments, catalogTimeout: Duration = .seconds(10), grace: Duration = .seconds(5),
                warn: @escaping @Sendable (String) -> Void, print: @escaping @Sendable (String) -> Void) throws(ProfileFileError) {
        (self.arguments, self.catalogTimeout, self.grace, self.warn, self.print) = (arguments, catalogTimeout, grace, warn, print)
        output = try Self.target(arguments.output)
        csv = if let path = arguments.csv { try Self.target(path) } else { nil }
        let destinations = [("--output", output)] + (csv.map { [("--csv", $0)] } ?? [])
        let inputs = [("--compare", arguments.compare), ("--budget", arguments.budget)].compactMap { flag, path in
            path.map { (flag, URL(fileURLWithPath: $0)) }
        }
        for (index, destination) in destinations.enumerated() {
            for other in Array(destinations.dropFirst(index + 1)) + inputs where Self.pathIdentity(destination.1) == Self.pathIdentity(other.1) {
                throw ProfileFileError("\(destination.0) and \(other.0) must refer to different files")
            }
        }
        budgets = if let path = arguments.budget { try ProfileBudgets.load(URL(fileURLWithPath: path)) } else { nil }
        baseline = if let path = arguments.compare { try ReportFile.load(URL(fileURLWithPath: path)) } else { nil }
    }

    /// Resolve the parent even before a new destination exists, and respect the volume's case rules.
    private static func pathIdentity(_ url: URL) -> String {
        let standardized = url.standardizedFileURL
        let parent = standardized.deletingLastPathComponent().resolvingSymlinksInPath()
        let resolved = parent.appendingPathComponent(standardized.lastPathComponent).resolvingSymlinksInPath()
        let caseSensitive = try? resolved.deletingLastPathComponent().resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames
        return caseSensitive == false ? resolved.path.lowercased() : resolved.path
    }

    private static func target(_ path: String) throws(ProfileFileError) -> URL {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path, isDirectory: &directory), directory.boolValue else {
            throw ProfileFileError("\(url.deletingLastPathComponent().path) is not a directory")
        }
        guard !FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) || !directory.boolValue else {
            throw ProfileFileError("\(url.path) is a directory")
        }
        return url
    }

    /// Cancel the calling task to stop the run; what was measured is still written.
    public func run(opening open: @Sendable () async throws -> any HostChannel) async -> Int32 {
        let channel: any HostChannel
        do { channel = try await open() } catch {
            if Task.isCancelled { say("Cancelled"); return Exit.cancelled }
            say("\(error)")
            return Exit.failed
        }
        let code = await run(on: channel)
        await channel.close()
        return code
    }

    func run(on channel: any HostChannel) async -> Int32 {
        let client = ChannelProfilingClient(channel)
        if case .unsupported(let reason) = await client.readiness() { say(reason); return Exit.failed }
        let request: ProfileRequest
        do {
            let entry = try await story(from: channel)
            request = try makeRequest(entry)
        } catch let error as ProfileFileError { say(error.message); return Exit.usage } catch {
            if Task.isCancelled { say("Cancelled"); return Exit.cancelled }
            say("\(error)")
            return Exit.failed
        }
        let process = channel.hello.process
        say("Profiling \(request.selection.story) in \(process.title) (\(process.configuration.rawValue), \(process.platform.rawValue) \(process.osVersion), \(process.device)): "
            + "\(request.scenario.summary), \(request.warmup) warm-up and \(request.iterations) measured iterations")
        let report: ProfileReport
        do {
            let steps = Steps()
            report = try await ProfileCollector.report(request, on: client, grace: grace) { completed, total in
                if await steps.isNew(completed, total) { say("  \(completed) of \(total)") }
            }
        } catch {
            say(error.code == .disconnected ? "The preview host stopped during the run: \(error)" : "\(error)")
            return error.code == .cancelled || Task.isCancelled ? Exit.cancelled : Exit.failed
        }
        return finish(report, cancelled: Task.isCancelled)
    }

    /// The story as the host declares it. Keeps reading events afterwards: a host may print logs
    /// for as long as it runs.
    private func story(from channel: any HostChannel) async throws -> StoryEntry {
        let (catalogs, found) = AsyncStream<CatalogPayload>.makeStream(bufferingPolicy: .bufferingOldest(1))
        Task {
            for await event in channel.events {
                switch event {
                case .catalog(let payload): found.yield(payload)
                case .log(let line): say("host: \(line)")
                default: break
                }
            }
            found.finish()
        }
        let timeout = Task { try await Task.sleep(for: catalogTimeout); found.finish() }
        defer { timeout.cancel() }
        guard let payload = await catalogs.first(where: { _ in true }) else {
            throw WireFailure(.timedOut, "The preview host sent no catalog")
        }
        let index: StoryIndex
        do { index = try StoryIndex.decode(payload.index) } catch { throw WireFailure(.malformed, "The catalog of the preview host cannot be read: \(error)") }
        guard let entry = index.stories.first(where: { $0.id == arguments.story }) else {
            let known = index.stories.prefix(20).map { "  \($0.id)" }.joined(separator: "\n")
            throw ProfileFileError("The project has no story \(arguments.story)." + (known.isEmpty ? "" : " It has:\n\(known)" + (index.stories.count > 20 ? "\n  … and \(index.stories.count - 20) more" : "")))
        }
        return entry
    }

    private func makeRequest(_ entry: StoryEntry) throws(ProfileFileError) -> ProfileRequest {
        var args: [String: ArgValue] = [:]
        for pair in arguments.args {
            guard let equals = pair.firstIndex(of: "=") else { throw ProfileFileError("--arg needs name=value, not \"\(pair)\"") }
            let spec = try entry.args.named(String(pair[..<equals]))
            args[spec.name] = try spec.parse(String(pair[pair.index(after: equals)...]))
        }
        return ProfileRequest(selection: Selection(story: entry.id, args: args), scenario: try ProfileScenario(parsing: arguments.scenario, args: entry.args),
                              warmup: arguments.warmup, iterations: arguments.iterations, timeoutMillis: arguments.timeoutMillis, label: arguments.label)
    }

    private func finish(_ report: ProfileReport, cancelled: Bool) -> Int32 {
        do {
            try ReportFile.json(report).write(to: output, options: .atomic)
            if let csv { try ReportCSV.data(report).write(to: csv, options: .atomic) }
        } catch {
            say("Cannot write the report: \(error.localizedDescription)")
            return Exit.failed
        }
        for summary in report.summaries { say(Self.line(summary)) }
        if let longest = report.spans.map(\.durationMillis).max() {
            // The summary above leaves the warm-up out, this list does not.
            let warmup = report.spans.count { $0.iteration < report.request.warmup }
            say("Main-thread stalls in the whole run: \(report.spans.count), longest \(MetricUnit.milliseconds.text(longest))" + (warmup > 0 ? ", \(warmup) in the warm-up" : ""))
        }
        if let baseline { compare(ProfileComparison(baseline: baseline, candidate: report)) }
        say("Report: \(output.path)" + (csv.map { "\nSamples: \($0.path)" } ?? ""))
        if cancelled || report.outcome == .cancelled { say("Cancelled: the report holds only what was measured until then"); return Exit.cancelled }
        guard report.outcome == .completed else {
            say("The run \(report.outcome == .timedOut ? "timed out" : "failed")" + (report.problem.map { ": \($0)" } ?? ""))
            return Exit.failed
        }
        guard let budgets else { return Exit.done }
        let results = budgets.evaluate(report)
        if results.isEmpty { warn(Self.plain("No budget in \(arguments.budget ?? "the file") is for \(report.request.selection.story)")) }
        for result in results { say("\(result.passed ? "✓" : "✗") \(result.message)") }
        return results.allSatisfy(\.passed) ? Exit.done : Exit.failed
    }

    private func compare(_ comparison: ProfileComparison) {
        say("Change of the median from \(arguments.compare ?? "the baseline"):")
        for warning in comparison.warnings { say("  ! \(warning.message)") }
        for change in comparison.changes {
            var line = "  \(change.title): "
            if let a = change.baseline, let b = change.candidate, let delta = change.change {
                let scale = ValueScale(change.unit, for: [a.p50, b.p50])
                line += "\(scale.text(a.p50)) → \(scale.text(b.p50)) (\(scale.text(delta, signed: true))" + (change.percent.map { String(format: ", %+.1f%%", $0) } ?? "") + "), "
            }
            let verdict = switch change.verdict {
            case .beyondSpread: "more than the spread of both runs"
            case .withinSpread: "within the spread"
            case .unknown(let reason): "no verdict: \(reason)"
            }
            say(line + verdict)
        }
    }

    static func line(_ summary: MetricSummary) -> String {
        guard let d = summary.distribution else { return "\(summary.series.title): unknown (\(summary.missing ?? "not measured"))" }
        let scale = ValueScale(summary.series.unit, for: [d.min, d.max])
        var line = "\(summary.series.title): p50 \(scale.text(d.p50)), p95 \(scale.text(d.p95)), min \(scale.text(d.min)), max \(scale.text(d.max)), n \(d.count)"
        if let memory = summary.memory { line += ", peak \(scale.text(memory.peak)), change \(scale.text(memory.delta, signed: true))" }
        if case .estimated(let reason) = summary.series.availability { line += " (estimated: \(reason))" }
        return line
    }

    /// Titles, logs and reasons come from the project: without this they could send escape
    /// sequences to the terminal.
    private static func plain(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { $0 == "\n" || $0.properties.generalCategory != .control }))
    }
    private func say(_ text: String) { print(Self.plain(text)) }
}

/// Lets about ten progress lines through, however long the run is.
private actor Steps {
    private var last = -1
    func isNew(_ completed: Int, _ total: Int) -> Bool {
        let step = total > 0 ? Int(min(max(Double(completed) / Double(total), 0), 1) * 10) : 0
        guard step != last else { return false }
        last = step
        return true
    }
}
