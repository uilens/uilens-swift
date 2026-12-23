import Foundation
import Testing
import UILensCore
import UILensProtocol
@testable import UILensProfile

@Suite("Comparison") struct ComparisonTests {
    let steady = [10.0, 10.2, 9.8, 10.1, 9.9]

    func compare(_ a: [Double], _ b: [Double], unit: MetricUnit = .milliseconds) throws -> MetricChange {
        try #require(ProfileComparison(baseline: Fixture.report([Fixture.series(Fixture.mount, "Mount", unit, a)]),
                                       candidate: Fixture.report([Fixture.series(Fixture.mount, "Mount", unit, b)])).changes.first)
    }

    @Test func aChangeBeyondBothSpreads() throws {
        let change = try compare(steady, steady.map { $0 + 5 })
        #expect(abs((change.change ?? 0) - 5) < 1e-9 && abs((change.percent ?? 0) - 50) < 1e-9)
        #expect(change.verdict == .beyondSpread)
        #expect(try compare(steady.map { $0 + 5 }, steady).verdict == .beyondSpread, "in both directions")
    }
    @Test func theWiderRunDecides() throws {
        #expect(try compare(steady, [5, 9, 12, 16, 20]).verdict == .withinSpread, "a change of 2 against an interquartile range of 7")
        #expect(try compare(steady, steady).verdict == .withinSpread)
        #expect(try compare([4, 4, 4, 4, 4], [4, 4, 4, 4, 4]).verdict == .withinSpread, "no spread and no change")
    }
    @Test func tooFewSamplesGiveNumbersButNoVerdict() throws {
        let change = try compare([10, 10], [20, 20])
        #expect(change.percent == 100)
        guard case .unknown = change.verdict else { Issue.record("\(change.verdict)"); return }
    }
    @Test func percentOfZeroIsUnknown() throws {
        let change = try compare([0, 0, 0, 0, 0], [3, 3, 3, 3, 3], unit: .count)
        #expect(change.change == 3 && change.percent == nil && change.verdict == .beyondSpread)
    }
    @Test func warmupIsLeftOut() {
        let a = Fixture.report([Fixture.series(Fixture.mount, "Mount", .milliseconds, [900, 900, 900] + steady, warmup: 3)])
        #expect(ProfileComparison(baseline: a, candidate: a).changes[0].baseline?.max == 10.2)
    }
    @Test func missingMetricsAreNamedNotZero() throws {
        let a = Fixture.report([Fixture.series(Fixture.mount, "Mount", .milliseconds, steady), Fixture.series(Fixture.fps, "FPS", .framesPerSecond, steady)])
        let b = Fixture.report([Fixture.series(Fixture.mount, "Mount", .milliseconds, [], availability: .unsupported("no API")), Fixture.series(Fixture.gpu, "GPU", .milliseconds, steady)])
        let changes = ProfileComparison(baseline: a, candidate: b).changes
        #expect(changes.map(\.metric) == [Fixture.mount, Fixture.gpu, Fixture.fps])
        #expect(changes.allSatisfy { $0.change == nil && $0.percent == nil })
        #expect(changes[0].verdict == .unknown("New run: no API"))
    }
    @Test func anotherDefinitionIsAnotherQuantity() {
        let a = Fixture.report([Fixture.series(Fixture.mount, "Mount", .milliseconds, steady, definition: "one")])
        let b = Fixture.report([Fixture.series(Fixture.mount, "Mount", .milliseconds, steady, definition: "two")])
        #expect(ProfileComparison(baseline: a, candidate: b).changes[0].change == nil)
    }

    @Test func equalConditionsWarnAboutNothing() {
        var elsewhere = Fixture.process
        (elsewhere.pid, elsewhere.executable) = (1, "/other/checkout/KitPreview")
        var b = Fixture.report([], process: elsewhere)
        b.context.commit = "def"
        #expect(ProfileComparison(baseline: Fixture.report([]), candidate: b).warnings.isEmpty, "a commit, a pid and a checkout may differ")
    }
    @Test func everyConditionThatDiffersIsNamed() throws {
        var dark = StoryEnvironment(); dark.appearance = .dark
        let selection = Selection(story: try StoryId("design-system/card--long"), args: ["title": .text("Hi")], environment: dark)
        var process = Fixture.process
        (process.title, process.platform, process.osVersion, process.device, process.configuration) = ("Other", .iOS, "26.0.0", "iPhone18,1", .optimized)
        var b = Fixture.report([], outcome: .cancelled, selection: selection, scenario: .observe(durationMillis: 5), process: process, toolchain: "Swift 6.4")
        (b.context.protocolVersion, b.context.sdkVersion, b.request.warmup) = (ProtocolVersion(1, 1), "9", 0)
        #expect(ProfileComparison(baseline: Fixture.report([]), candidate: b).warnings.map(\.what)
            == ["Story", "Args", "Environment", "Scenario", "Warm-up", "Target", "Platform", "OS version", "Device", "Configuration", "UILens version", "Protocol", "Toolchain", "Outcome"])
    }
    @Test func anUnrecordedToolchainIsNotCalledEqual() {
        let a = Fixture.report([], toolchain: nil)
        #expect(ProfileComparison(baseline: a, candidate: a).warnings.map(\.what) == ["Toolchain"])
    }
}

@Suite("Summary") struct SummaryTests {
    @Test func aMetricWithoutSamplesSaysWhy() {
        func missing(_ s: MetricSeries) -> String? { let m = MetricSummary(s); #expect(m.distribution == nil); return m.missing }
        #expect(missing(Fixture.series(Fixture.gpu, "GPU", .milliseconds, [], availability: .unsupported("no API"))) == "no API")
        #expect(missing(Fixture.series(Fixture.gpu, "GPU", .milliseconds, [1], availability: .unavailable("covered"))) == "covered", "stray samples do not count")
        #expect(missing(Fixture.series(Fixture.gpu, "GPU", .milliseconds, [1, 2], warmup: 2))?.contains("warm-up") == true)
        #expect(missing(Fixture.series(Fixture.gpu, "GPU", .milliseconds, []))?.contains("first sample") == true)
    }
    @Test func memoryPeakAndDelta() throws {
        let cold = MetricSeries(metric: Fixture.mount, title: "Mount", unit: .milliseconds, definition: "", availability: .measured,
                                samples: [ProfileSample(iteration: 0, temperature: .cold, warmup: false, value: 90), ProfileSample(iteration: 1, temperature: .warm, warmup: false, value: 5)])
        #expect(MetricSummary(cold).distribution?.max == 5, "a cold start without a warm-up decides nothing")
        var only = cold
        only.samples.removeLast()
        #expect(MetricSummary(only).missing == "Only the cold start was measured; measure more iterations")
        let memory = try #require(MetricSummary(Fixture.series(Fixture.memory, "Memory", .bytes, [100, 500, 90, 80], warmup: 2)).memory)
        #expect(memory.peak == 500 && memory.delta == -20)
        #expect(MetricSummary(Fixture.series(Fixture.mount, "Mount", .milliseconds, [1])).memory == nil)
        #expect(MetricSummary(Fixture.series(MetricId(rawValue: "process.footprint.delta"), "Change", .bytes, [1, 2])).memory == nil, "the change of a change means nothing")
    }
    @Test func unitsScaleTogether() {
        let scale = ValueScale(.bytes, for: [1000, 3 * 1_048_576])
        #expect(scale.text(3 * 1_048_576) == "3.00 MB" && scale.number(1000) == "0.00")
        #expect(MetricUnit.count.text(3) == "3" && MetricUnit.milliseconds.text(-1.5, signed: true) == "-1.50 ms")
    }
    @Test func theFirstOfARepeatedMetricCounts() {
        let twice = Fixture.report([Fixture.series(Fixture.mount, "First", .milliseconds, [1]), Fixture.series(Fixture.mount, "Second", .milliseconds, [2])])
        #expect(twice.summaries.map(\.series.title) == ["First"])
        let comparison = ProfileComparison(baseline: twice, candidate: twice)
        #expect(comparison.changes.map(\.baseline?.p50) == [1] && comparison.changes.map(\.candidate?.p50) == [1])
    }
    @Test func aClockNoIntHoldsIsStillCompared() {
        var environment = StoryEnvironment(); environment.now = Date(timeIntervalSince1970: 1e300)
        let odd = Fixture.report([], selection: Selection(story: Fixture.story, environment: environment))
        #expect(ProfileComparison(baseline: Fixture.report([]), candidate: odd).warnings.map(\.what) == ["Environment"])
    }
    @Test func aRepeatedMetricCountsOnce() {
        let s = Fixture.series(Fixture.mount, "Mount", .milliseconds, [1])
        #expect(Fixture.report([s, s]).summaries.count == 1)
        #expect(ProfileComparison(baseline: Fixture.report([s, s]), candidate: Fixture.report([s, s])).changes.count == 1)
    }
}

@Suite("Budgets") struct BudgetTests {
    func budgets(_ body: String) throws -> ProfileBudgets { try ProfileBudgets.decode(Data(#"{"schemaVersion": 1, "budgets": [\#(body)]}"#.utf8)) }

    @Test func storyAndTitleGroups() throws {
        let file = try budgets(#"""
        {"story": "design-system/card--default", "metric": "mount", "statistic": "p95", "limit": 16},
        {"title": "Design System", "metric": "mount", "statistic": "max", "limit": 10},
        {"title": "Design System/Card", "metric": "mount", "statistic": "p50", "limit": 9},
        {"title": "Design", "metric": "mount", "statistic": "p50", "limit": 1},
        {"title": "Design System/Car", "metric": "mount", "statistic": "p50", "limit": 1}
        """#)
        let results = file.evaluate(Fixture.full())
        #expect(results.count == 3, "a prefix of a word is not a group")
        #expect(results.map(\.passed) == [true, false, true])
        #expect(results[1].status == .exceeded(12.8))
        #expect(results[1].message == "Mount to first commit max 12.80 ms, limit 10.00 ms")
    }
    @Test func aBudgetThatCannotBeCheckedIsNotMet() throws {
        let file = try budgets(#"{"title": "Design System", "metric": "gpu", "statistic": "p50", "limit": 1}, {"title": "Design System", "metric": "typo", "statistic": "p50", "limit": 1}"#)
        let results = file.evaluate(Fixture.full())
        #expect(results.allSatisfy { !$0.passed } && results.count == 2)
        #expect(results[0].message.contains("no public API"))
    }
    @Test func framesPerSecondAreAFloor() throws {
        #expect(try budgets(#"{"title": "Design System", "metric": "fps", "statistic": "p50", "limit": 60}"#).evaluate(Fixture.full())[0].passed)
        #expect(try !budgets(#"{"title": "Design System", "metric": "fps", "statistic": "p50", "limit": 120}"#).evaluate(Fixture.full())[0].passed)
    }
    @Test(arguments: [
        #"{"metric": "mount", "statistic": "p95", "limit": 16}"#,
        #"{"story": "a--b", "title": "A", "metric": "mount", "statistic": "p95", "limit": 16}"#,
        #"{"story": "a--b", "metric": "mount", "statistic": "p99", "limit": 16}"#,
        #"{"story": "a--b", "metric": "mount", "statistic": "p95", "limit": -1}"#,
        #"{"title": "A//B", "metric": "mount", "statistic": "p95", "limit": 1}"#,
    ]) func badBudgetsAreRefused(_ body: String) {
        #expect(throws: ProfileFileError.self) { try budgets(body) }
    }
    @Test func roundTripAndVersion() throws {
        let file = ProfileBudgets([.init(scope: .title(try TitlePath.parse("Design System/Card")), metric: Fixture.mount, statistic: .p95, limit: 16)])
        #expect(try ProfileBudgets.decode(JSONEncoder().encode(file)) == file)
        #expect(throws: ProfileFileError("b.json has schemaVersion 2; this UILens reads 1")) { try ProfileBudgets.decode(Data(#"{"schemaVersion": 2}"#.utf8), name: "b.json") }
    }
}

@Suite("Report files") struct ReportFileTests {
    @Test func jsonRoundTripKeepsEveryRawSample() throws {
        let folder = try TemporaryFolder()
        let url = folder.url.appendingPathComponent("r.json")
        try ReportFile.json(Fixture.full()).write(to: url)
        #expect(try ReportFile.load(url) == Fixture.full())
    }
    @Test func unknownMetricsAndKeysAreKeptOrIgnored() throws {
        var report = Fixture.report([Fixture.series(MetricId(rawValue: "from.the.future"), "New", .count, [1, 2])])
        report.request.label = "x"
        let text = String(decoding: try ReportFile.json(report), as: UTF8.self).replacingOccurrences(of: "\"spans\"", with: "\"later\" : 1, \"spans\"")
        #expect(try ReportFile.decode(Data(text.utf8)) == report)
    }
    @Test func otherVersionsAndOtherFilesAreNamed() throws {
        #expect(throws: ProfileFileError("old.json has schemaVersion 7; this UILens reads 1")) { try ReportFile.decode(Data(#"{"schemaVersion": 7, "x": 1}"#.utf8), name: "old.json") }
        for text in ["", "[]", "{}", "not json", #"{"schemaVersion": 1}"#] {
            #expect(throws: ProfileFileError.self) { try ReportFile.decode(Data(text.utf8)) }
        }
    }
    @Test func aMetricGivenTwiceIsRefused() throws {
        let s = Fixture.series(Fixture.mount, "Mount", .milliseconds, [1])
        let data = try ReportFile.json(Fixture.report([s, s]))
        #expect(throws: ProfileFileError("twice.json has the metric \"mount\" twice, so it is unclear which one counts")) { try ReportFile.decode(data, name: "twice.json") }
    }
    @Test func sizeAndKindAreCheckedBeforeReading() throws {
        let folder = try TemporaryFolder()
        let url = folder.url.appendingPathComponent("big.json")
        try Data(count: 2048).write(to: url)
        #expect(throws: ProfileFileError.self) { try ReportFile.read(url, limit: 1024) }
        #expect(throws: ProfileFileError.self) { try ReportFile.load(folder.url) }
        #expect(throws: ProfileFileError.self) { try ReportFile.load(folder.url.appendingPathComponent("none.json")) }
    }
}

@Suite("CSV") struct CSVTests {
    /// A strict RFC 4180 reader, so the writer is checked by something other than itself.
    static func parse(_ text: String) throws -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = "", quoted = false
        var scalars = Array(text.unicodeScalars)[...]
        while let c = scalars.popFirst() {
            if quoted {
                if c != "\"" { field.unicodeScalars.append(c) } else if scalars.first == "\"" { scalars.removeFirst(); field += "\"" } else { quoted = false }
            } else if c == "\"" { try #require(field.isEmpty); quoted = true } else if c == "," { row.append(field); field = "" } else if c == "\r" {
                try #require(scalars.popFirst() == "\n")
                rows.append(row + [field]); (row, field) = ([], "")
            } else { try #require(c != "\n"); field.unicodeScalars.append(c) }
        }
        try #require(!quoted && field.isEmpty && row.isEmpty, "the last row ends with CRLF")
        return rows
    }

    @Test func oneRowPerRawSampleWithTheExactValue() throws {
        let report = Fixture.full()
        let rows = try Self.parse(String(decoding: ReportCSV.data(report), as: UTF8.self))
        #expect(rows[0] == ReportCSV.header)
        #expect(rows.allSatisfy { $0.count == ReportCSV.header.count })
        #expect(rows.dropFirst().map { Double($0[10]) } == report.series.flatMap(\.samples).map { Optional($0.value) })
        #expect(rows[1][7...] == ["0", "cold", "true", "31.4"])
        #expect(rows[4][7...] == ["3", "warm", "false", "8.31"])
        #expect(!rows.contains { $0[3] == "gpu" }, "no row, rather than a zero")
    }
    @Test func quotingSurvivesTheRoundTrip() throws {
        let label = "a \"quoted\", label\r\nand a\nline"
        let rows = try Self.parse(String(decoding: ReportCSV.data(Fixture.report([Fixture.series(Fixture.mount, "Mount, ms", .milliseconds, [1])], label: label)), as: UTF8.self))
        #expect(rows[1][2] == label && rows[1][4] == "Mount, ms")
    }
    @Test(arguments: ["=HYPERLINK(\"http://x\")", "+1", "-1", "@SUM(A1)", "\t=1", "\r=1", " =1", "\u{FF1D}1"]) func formulasBecomeText(_ text: String) throws {
        let rows = try Self.parse(String(decoding: ReportCSV.data(Fixture.report([Fixture.series(MetricId(rawValue: text), text, .milliseconds, [-1])], label: text)), as: UTF8.self))
        #expect([rows[1][2], rows[1][3], rows[1][4]] == Array(repeating: "'" + text, count: 3))
        #expect(rows[1][10] == "-1.0", "a number UILens wrote is no formula")
    }
}

@Suite("Scenario") struct ScenarioTests {
    let args = [try! ArgSpec(name: "size", type: .integer, control: .range(1, 9, step: 1)), try! ArgSpec(name: "on", type: .boolean),
                try! ArgSpec(name: "tint", type: .color), try! ArgSpec(name: "place", type: .alignment(axis: .both)), try! ArgSpec(name: "raw", type: .other(typeName: "X"))]

    @Test(arguments: ["mount", "observe:250", "interaction:open sheet", "arg-change:size=1,9", "arg-change:on=false,true",
                      "arg-change:tint=#FF0000,#00FF00", "arg-change:place=top-leading,bottom-center"]) func whatIsShownCanBeTyped(_ text: String) throws {
        #expect(try ProfileScenario(parsing: text, args: args).summary == text)
    }
    @Test(arguments: ["", "mount:1", "observe", "observe:0", "interaction:", "arg-change:size", "arg-change:size=1", "arg-change:size=1,1", "arg-change:size=1,99",
                      "arg-change:nope=1,2", "arg-change:on=yes,no", "arg-change:raw=a,b", "scroll"]) func badScenariosAreRefused(_ text: String) {
        #expect(throws: ProfileFileError.self) { try ProfileScenario(parsing: text, args: args) }
    }
}
