import Foundation
import Testing
import UILensCore
import UILensProfile
import UILensProtocol
@testable import UILensManager

@MainActor
@Suite("Profiling model") struct ProfilingModelTests {
    let selection = Selection(story: Fixture.story)

    func model(_ client: ScriptedClient) async -> ProfilingModel {
        let model = ProfilingModel(client: client, grace: .milliseconds(200))
        await model.refresh()
        return model
    }
    /// Waits for a state another task brings about.
    func wait(_ what: Comment, until done: () -> Bool) async {
        for _ in 0..<200 where !done() { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(done(), what)
    }

    @Test func startProgressAndReport() async throws {
        let client = ScriptedClient([.progress(5, 23), .untilCancelled, .report(Fixture.full())])
        let model = await model(client)
        #expect(model.phase == .idle && model.canStart)
        model.setup.label = "first"
        model.start(selection, args: [])
        #expect(model.phase == .running(completed: 0, total: 23) && !model.canStart)
        model.start(selection, args: [])
        await wait("progress arrives") { model.phase == .running(completed: 5, total: 23) }
        #expect(client.requests.count == 1, "a second start during a run does nothing")
        #expect(client.requests[0].label == "first" && client.requests[0].timeoutMillis == 60_000)
        await client.cancel()
        await model.finished()
        #expect(model.phase == .ended(.completed, nil) && model.report == Fixture.full() && model.reportIsCurrent)
        #expect(model.summaries.count == 5)
    }

    @Test func cancelKeepsThePartialReport() async throws {
        let model = await model(ScriptedClient([.progress(2, 23), .untilCancelled, .report(Fixture.full(.cancelled))]))
        model.start(selection, args: [])
        await wait("running") { model.phase == .running(completed: 2, total: 23) }
        model.cancel()
        #expect(model.phase == .stopping(completed: 2, total: 23))
        await model.finished()
        #expect(model.phase == .ended(.cancelled, nil) && model.report?.outcome == .cancelled)
    }

    @Test func cancelOfASilentHostEnds() async throws {
        let model = await model(ScriptedClient([.untilCancelled, .untilCancelled, .end]))
        model.start(selection, args: [])
        model.cancel()
        await model.finished()
        guard case .ended(.cancelled, _?) = model.phase else { Issue.record("\(model.phase)"); return }
        #expect(model.report == nil)
    }

    @Test func crashKeepsTheEarlierReportMarkedAsEarlierAndASecondRunRecovers() async throws {
        let client = ScriptedClient([.report(Fixture.full())])
        let model = await model(client)
        model.start(selection, args: [])
        await model.finished()
        client.set([.progress(1, 23), .fail(WireFailure(.disconnected, "exit code 11"))], readiness: .noHost)
        model.start(selection, args: [])
        await model.finished()
        #expect(model.phase == .crashed("exit code 11") && model.readiness == .noHost && !model.canStart)
        #expect(model.report != nil && !model.reportIsCurrent)
        model.start(selection, args: [])
        #expect(client.requests.count == 2, "nothing starts without a host")
        client.set([.report(Fixture.full(factor: 2))], readiness: .ready(Fixture.process))
        await model.refresh()
        model.start(selection, args: [])
        await model.finished()
        #expect(model.phase == .ended(.completed, nil) && model.reportIsCurrent && model.report == Fixture.full(factor: 2))
    }

    @Test func refusalsAndTimeouts() async throws {
        let client = ScriptedClient([.fail(WireFailure(.storyFailed, "no nib"))])
        let model = await model(client)
        model.start(selection, args: [])
        await model.finished()
        #expect(model.phase == .ended(.failed, "no nib"))
        client.set([.fail(WireFailure(.timedOut, "slow"))])
        model.start(selection, args: [])
        await model.finished()
        #expect(model.phase == .ended(.timedOut, "slow"))
    }

    @Test func hostsThatCannotProfile() async {
        for readiness in [ProfilingReadiness.noHost, .unsupported("built with 0.0")] {
            let model = await model(ScriptedClient([], readiness: readiness))
            model.start(selection, args: [])
            #expect(model.phase == .idle && ProfilingStatus.host(model.readiness) != nil)
        }
    }

    @Test func everyStateReadsDifferently() {
        let hosts = [nil, ProfilingReadiness.noHost, .unsupported("x")].map { ProfilingStatus.host($0)! }
        let phases: [ProfilingModel.Phase] = [.running(completed: 1, total: 2), .stopping(completed: 1, total: 2), .ended(.completed, nil), .ended(.cancelled, nil),
                                              .ended(.timedOut, nil), .ended(.failed, nil), .crashed("x")]
        let all = hosts + phases.map { ProfilingStatus.run($0)! }
        #expect(Set(all.map(\.title)).count == all.count && Set(all.map(\.symbol)).count == all.count)
        #expect(ProfilingStatus.host(.ready(Fixture.process)) == nil && ProfilingStatus.run(.idle) == nil)
    }

    @Test func aBadSetupIsExplainedAndNothingIsSent() async throws {
        let client = ScriptedClient([]), model = await model(client)
        model.setup.iterations = 0
        model.start(selection, args: [])
        #expect(model.problem?.contains("Iterations") == true && model.phase == .idle && client.requests.isEmpty)
        model.setup.iterations = 1
        (model.setup.kind, model.setup.arg, model.setup.values) = (.argChange, "on", "false")
        model.start(selection, args: [try ArgSpec(name: "on", type: .boolean)])
        #expect(model.problem?.contains("two different") == true && client.requests.isEmpty)
    }

    @Test func suggestedValuesAreAccepted() throws {
        for spec in [try ArgSpec(name: "a", type: .boolean), try ArgSpec(name: "a", type: .enumeration(["x", "y"])), try ArgSpec(name: "a", type: .integer, control: .range(1, 5, step: 1)),
                     try ArgSpec(name: "a", type: .decimal, control: .range(0, 0.5, step: 0.1))] {
            var setup = ProfilingSetup()
            (setup.kind, setup.arg, setup.values) = (.argChange, "a", ProfilingSetup.suggestedValues(for: spec))
            #expect(throws: Never.self) { try setup.request(selection, args: [spec]) }
        }
    }

    @Test func aRangeNoIntHoldsSuggestsNothing() throws {
        for (lo, hi) in [(0, 1e300), (-1e300, 0), (0.5, 9)] {
            #expect(ProfilingSetup.suggestedValues(for: try ArgSpec(name: "a", type: .integer, control: .range(min: lo, max: hi, step: 1))) == "")
        }
    }
    @Test func baselineAndBudgets() async throws {
        let folder = try TemporaryFolder(), client = ScriptedClient([.report(Fixture.full())]), model = await model(client)
        model.start(selection, args: [])
        await model.finished()
        model.useAsBaseline()
        client.set([.report(Fixture.full(factor: 2))])
        model.start(selection, args: [])
        await model.finished()
        #expect(model.comparison?.changes.first?.verdict == .beyondSpread)
        try Data(#"{"schemaVersion": 1, "budgets": [{"title": "Design System", "metric": "mount", "statistic": "p95", "limit": 1}]}"#.utf8).write(to: folder.url.appendingPathComponent("b.json"))
        model.loadBudgets(folder.url.appendingPathComponent("b.json"))
        #expect(model.budgetResults.map(\.passed) == [false])
        model.loadBaseline(folder.url.appendingPathComponent("b.json"))
        #expect(model.problem != nil && model.baselineName != "b.json", "the old baseline stays")
        model.clearBaseline(); model.clearBudgets()
        #expect(model.comparison == nil && model.budgetResults.isEmpty)
    }

    @Test func thinningKeepsTheExtremes() {
        var values = Array(repeating: 5.0, count: 5000)
        (values[1234], values[4321]) = (99, 0.1)
        let samples = Fixture.series(Fixture.mount, "Mount", .milliseconds, values).samples, thin = SampleChart.thinned(samples)
        #expect(thin.count <= SampleChart.limit && thin.contains { $0.value == 99 } && thin.contains { $0.value == 0.1 })
        #expect(thin.map(\.iteration) == thin.map(\.iteration).sorted())
        #expect(SampleChart.thinned(Array(samples.prefix(50))).count == 50)
    }
}
