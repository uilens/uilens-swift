import Foundation
import Testing
import UILensCore
import UILensProtocol
@testable import UILensProfile

@Suite("uilens profile arguments") struct ProfileArgumentsTests {
    @Test func everyOption() throws {
        let a = try ProfileArguments(["--story", "a--b", "--project-dir", "/p", "--scenario", "observe:5", "--arg", "x=1", "--arg", "y=a=b", "--warmup", "0", "--repeat", "7",
                                      "--timeout", "900", "--output", "o.json", "--csv", "o.csv", "--budget", "b.json", "--compare", "c.json", "--release", "--label", "L", "--simulator", "U"])
        #expect((a.story.value, a.projectDirectory, a.scenario, a.args) == ("a--b", "/p", "observe:5", ["x=1", "y=a=b"]))
        #expect((a.warmup, a.iterations, a.timeoutMillis, a.release) == (0, 7, 900, true))
        #expect((a.output, a.csv, a.budget, a.compare, a.label, a.simulator) == ("o.json", "o.csv", "b.json", "c.json", "L", "U"))
        let least = try ProfileArguments(["--story", "a--b", "--output", "o"])
        #expect((least.warmup, least.iterations, least.timeoutMillis, least.release, least.budget) == (3, 20, 60_000, false, nil))
    }
    @Test(arguments: [[], ["--story", "a"], ["--output", "o"], ["--story", "", "--output", "o"], ["--story", "a", "--output"], ["--story", "a", "--output", "o", "--nope", "1"],
                      ["--story", "a", "--output", "o", "--repeat", "0"], ["--story", "a", "--output", "o", "--repeat", "2.5"], ["--story", "a", "--output", "o", "--warmup", "-1"],
                      ["--story", "a", "--output", "o", "--timeout", "0"]]) func mistakesAreNamed(_ arguments: [String]) {
        #expect(throws: ProfileFileError.self) { try ProfileArguments(arguments) }
    }
}

@Suite("uilens profile") struct ProfileJobTests {
    static let entry = try! StoryEntry(title: .parse("Design System/Card"), name: "Default", args: [ArgSpec(name: "count", type: .integer)])
    static let catalog = Message.catalog(CatalogPayload(index: try! StoryIndex(stories: [entry]).encode(), appleIndex: Data(), issues: []))

    struct Outcome { var code: Int32; var text: String; var warnings: String; var channel: FakeChannel }

    func run(_ client: ScriptedClient, _ folder: borrowing TemporaryFolder, extra: [String] = [], story: String = "design-system/card--default",
             events: [Message] = [catalog], capabilities: [Capability] = [.profiling], ends: Bool = false, stopAfter: Duration? = nil) async throws -> Outcome {
        let channel = FakeChannel(client, events: events, capabilities: capabilities, ends: ends), lines = Lines(), warnings = Lines()
        let arguments = try ProfileArguments(["--story", story, "--output", folder.path("out.json")] + extra)
        let job = try ProfileJob(arguments, catalogTimeout: .milliseconds(200), grace: .milliseconds(200), warn: { warnings.add($0) }) { lines.add($0) }
        let task = Task { await job.run { channel } }
        if let stopAfter { try await Task.sleep(for: stopAfter); task.cancel() }
        let code = await task.value
        #expect(channel.closed, "the host is stopped whatever happened")
        return Outcome(code: code, text: lines.text, warnings: warnings.text, channel: channel)
    }

    @Test func writesTheReportAndTheSamples() async throws {
        let folder = try TemporaryFolder(), client = ScriptedClient([.progress(1, 2), .progress(2, 2), .report(Fixture.full())])
        let result = try await run(client, folder, extra: ["--csv", folder.path("out.csv"), "--arg", "count=3", "--scenario", "arg-change:count=1,2", "--warmup", "1", "--repeat", "4"])
        #expect(result.code == 0)
        #expect(try ReportFile.load(folder.url.appendingPathComponent("out.json")) == Fixture.full())
        #expect(try String(contentsOf: folder.url.appendingPathComponent("out.csv"), encoding: .utf8).hasPrefix("story,"))
        let request = try #require(client.requests.first)
        #expect(request.selection.args == ["count": .integer(3)] && request.scenario == .argChange(arg: "count", values: [.integer(1), .integer(2)]))
        #expect((request.warmup, request.iterations) == (1, 4))
        #expect(result.text.contains("Main-thread stalls in the whole run: 2, longest 63.20 ms, 1 in the warm-up"))
        #expect(result.text.contains("GPU time: unknown (macOS has no public API"))
        #expect(result.text.contains("Mount to first commit: p50 8.60 ms"))
    }
    @Test func aBudgetFailsOnlyWhenAsked() async throws {
        let folder = try TemporaryFolder()
        try Data(#"{"schemaVersion": 1, "budgets": [{"title": "Design System", "metric": "mount", "statistic": "p95", "limit": 1}]}"#.utf8).write(to: folder.url.appendingPathComponent("b.json"))
        let client = ScriptedClient([.report(Fixture.full())])
        #expect(try await run(client, folder).code == 0)
        let gated = try await run(client, folder, extra: ["--budget", folder.path("b.json")])
        #expect(gated.code == 1 && gated.text.contains("✗ Mount to first commit p95"))
    }
    @Test func aFileWithoutABudgetForTheStoryWarnsApartFromTheResults() async throws {
        let folder = try TemporaryFolder()
        try Data(#"{"schemaVersion": 1, "budgets": [{"title": "Other", "metric": "mount", "statistic": "p95", "limit": 1}]}"#.utf8).write(to: folder.url.appendingPathComponent("b.json"))
        let result = try await run(ScriptedClient([.report(Fixture.full())]), folder, extra: ["--budget", folder.path("b.json")])
        #expect(result.code == 0 && result.warnings.contains("is for design-system/card--default") && !result.text.contains("No budget"))
    }
    @Test func comparisonIsPrintedAndNeverFails() async throws {
        let folder = try TemporaryFolder()
        try ReportFile.json(Fixture.full()).write(to: folder.url.appendingPathComponent("old.json"))
        let result = try await run(ScriptedClient([.report(Fixture.full(factor: 3))]), folder, extra: ["--compare", folder.path("old.json")])
        #expect(result.code == 0 && result.text.contains("+200.0%), more than the spread of both runs"))
    }
    @Test func cancelStillWritesThePartialReport() async throws {
        let folder = try TemporaryFolder(), client = ScriptedClient([.progress(1, 23), .untilCancelled, .report(Fixture.full(.cancelled))])
        let result = try await run(client, folder, stopAfter: .milliseconds(150))
        #expect(result.code == 130 && client.wasCancelled)
        #expect(try ReportFile.load(folder.url.appendingPathComponent("out.json")).outcome == .cancelled)
    }
    @Test func aHostThatIgnoresTheCancelIsGivenUp() async throws {
        let folder = try TemporaryFolder(), client = ScriptedClient([.untilCancelled, .untilCancelled, .end])
        let result = try await run(client, folder, stopAfter: .milliseconds(150))
        #expect(result.code == 130)
        #expect(!FileManager.default.fileExists(atPath: folder.path("out.json")), "no report is made up")
    }
    @Test func failuresOfTheRun() async throws {
        let folder = try TemporaryFolder()
        #expect(try await run(ScriptedClient([.report(Fixture.full(.timedOut))]), folder).code == 1)
        #expect(FileManager.default.fileExists(atPath: folder.path("out.json")), "a timed-out run keeps its samples")
        let crash = try await run(ScriptedClient([.progress(1, 2), .fail(WireFailure(.disconnected, "exit code 11"))]), folder)
        #expect(crash.code == 1 && crash.text.contains("The preview host stopped during the run: exit code 11"))
        #expect(try await run(ScriptedClient([.end]), folder).code == 1, "ended without a report")
        #expect(try await run(ScriptedClient([]), folder, capabilities: []).code == 1, "a host that cannot profile")
        #expect(try await run(ScriptedClient([]), folder, events: []).code == 1, "no catalog in time")
        #expect(try await run(ScriptedClient([]), folder, events: [], ends: true).code == 1, "gone before the catalog")
    }
    @Test func usageMistakesKnownOnlyFromTheCatalog() async throws {
        let folder = try TemporaryFolder(), client = ScriptedClient([.report(Fixture.full())])
        let unknown = try await run(client, folder, story: "nope--x")
        #expect(unknown.code == 64 && unknown.text.contains("design-system/card--default"))
        #expect(try await run(client, folder, extra: ["--arg", "nope=1"]).code == 64)
        #expect(try await run(client, folder, extra: ["--arg", "count=many"]).code == 64)
        #expect(client.requests.isEmpty)
    }
    @Test func filesAreCheckedBeforeAnythingIsBuilt() throws {
        let folder = try TemporaryFolder()
        for extra in [["--budget", folder.path("none")], ["--compare", folder.path("none")], ["--csv", folder.path("no/dir.csv")]] {
            let arguments = try ProfileArguments(["--story", "a", "--output", folder.path("o.json")] + extra)
            #expect(throws: ProfileFileError.self) { try ProfileJob(arguments, warn: { _ in }) { _ in } }
        }
    }
    @Test func rejectsCollidingReportPathsBeforeBuilding() throws {
        let folder = try TemporaryFolder(), fm = FileManager.default
        let output = folder.url.appendingPathComponent("out.json")
        let baseline = folder.url.appendingPathComponent("baseline.json")
        let budget = folder.url.appendingPathComponent("budget.json")
        try ReportFile.json(Fixture.full()).write(to: baseline)
        try Data(#"{"schemaVersion":1,"budgets":[]}"#.utf8).write(to: budget)
        let alias = folder.url.appendingPathComponent("alias")
        try fm.createSymbolicLink(at: alias, withDestinationURL: folder.url)
        for flags in [
            ["--output", output.path, "--csv", output.path],
            ["--output", output.path, "--csv", alias.appendingPathComponent("out.json").path],
            ["--output", baseline.path, "--compare", baseline.path],
            ["--output", budget.path, "--budget", budget.path],
            ["--output", output.path, "--csv", baseline.path, "--compare", baseline.path],
            ["--output", output.path, "--csv", budget.path, "--budget", budget.path],
        ] {
            let args = try ProfileArguments(["--story", "a--b"] + flags)
            #expect(throws: ProfileFileError.self) { try ProfileJob(args, warn: { _ in }) { _ in } }
        }
        #expect(!fm.fileExists(atPath: output.path))
        #expect(try ReportFile.load(baseline) == Fixture.full())
        #expect(try ProfileBudgets.load(budget).budgets.isEmpty)
    }

    @Test func aFailedBuildAndACancelledOne() async throws {
        let folder = try TemporaryFolder(), lines = Lines()
        let job = try ProfileJob(try ProfileArguments(["--story", "a", "--output", folder.path("o.json")]), warn: { _ in }) { lines.add($0) }
        #expect(await job.run { throw ProfileFileError("no build") } == 1)
        #expect(lines.text == "no build")
        let task = Task { await job.run { try await Task.sleep(for: .seconds(30)); throw ProfileFileError("late") } }
        task.cancel()
        #expect(await task.value == 130)
    }
    @Test func progressNoIntCanScaleIsNoTrap() async throws {
        let folder = try TemporaryFolder()
        #expect(try await run(ScriptedClient([.progress(.max, 1), .progress(.min, .max), .progress(1, -1), .report(Fixture.full())]), folder).code == 0)
    }
    @Test func hostLogsCannotDriveTheTerminal() async throws {
        let folder = try TemporaryFolder()
        let result = try await run(ScriptedClient([.report(Fixture.full())]), folder, events: [.log("\u{1B}[2Jhello\u{07}"), Self.catalog])
        #expect(result.text.contains("host: [2Jhello") && !result.text.contains("\u{1B}"))
    }
}
