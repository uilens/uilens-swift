import os
import UILensProtocol

/// Collects samples and closes intervals. Every interval is also a signpost, so Instruments shows
/// the same run: subsystem `UILens`, category Points of Interest.
@MainActor
final class Recorder {
    private struct Open { let start: Double; let name: StaticString; let state: OSSignpostIntervalState }

    private let signposter = OSSignposter(subsystem: "UILens", category: .pointsOfInterest)
    private let metrics: [Metric]
    private let names: [MetricId: StaticString]
    private var samples: [MetricId: [ProfileSample]] = [:]
    private var gaps: [MetricId: Availability] = [:]
    private var open: [MetricId: Open] = [:]
    private var whole: OSSignpostIntervalState?
    private(set) var spans: [ProfileSpan] = []
    private(set) var count = 0
    private(set) var iteration = 0
    private var temperature = ProfileSample.Temperature.warm, warmup = false

    init(_ scenario: ProfileScenario) {
        metrics = Metric.of(scenario)
        names = Dictionary(uniqueKeysWithValues: metrics.compactMap { m in m.signpost.map { (m.id, $0) } })
    }

    func beginIteration(_ iteration: Int, temperature: ProfileSample.Temperature, warmup: Bool) {
        (self.iteration, self.temperature, self.warmup) = (iteration, temperature, warmup)
        whole = signposter.beginInterval("iteration", id: signposter.makeSignpostID(), "\(iteration)")
    }

    func endIteration() {
        if let whole { signposter.endInterval("iteration", whole) }
        whole = nil
        open.values.forEach { signposter.endInterval($0.name, $0.state, "not observed") }
        open = [:]
    }

    func begin(_ id: MetricId, at start: Double) {
        guard let name = names[id] else { return }
        open[id] = Open(start: start, name: name, state: signposter.beginInterval(name, id: signposter.makeSignpostID()))
    }

    /// Does nothing for an interval that is not open, so the first of several possible ends counts.
    func end(_ id: MetricId, at end: Double) {
        guard let interval = open.removeValue(forKey: id) else { return }
        let millis = (end - interval.start) * 1000
        signposter.endInterval(interval.name, interval.state, "\(millis, format: .fixed(precision: 4)) ms")
        add(id, millis)
    }

    func add(_ id: MetricId, _ value: Double) {
        // A tenth of a microsecond is below what the clock resolves; more digits only grow the report.
        samples[id, default: []].append(ProfileSample(iteration: iteration, temperature: temperature, warmup: warmup, value: (value * 10_000).rounded() / 10_000))
        count += 1
    }

    /// Forgets the samples of the running iteration.
    func discardIteration() {
        for id in samples.keys { samples[id]?.removeAll { $0.iteration == iteration } }
    }

    /// Why a metric has no value in this run, or in some iterations of it.
    func missing(_ id: MetricId, _ why: Availability) { if gaps[id] == nil { gaps[id] = why } }

    func addSpan(_ name: String, start: Double, seconds: Double) {
        guard spans.count < ProfileRun.maxSpans else { return }
        spans.append(ProfileSpan(name: name, iteration: iteration, startMillis: start * 1000, durationMillis: seconds * 1000))
    }

    func series() -> [MetricSeries] {
        metrics.map { m in
            let values = samples[m.id] ?? []
            let availability = values.isEmpty ? gaps[m.id] ?? .unavailable("The run ended before this was observed") : m.quality
            return MetricSeries(metric: m.id, title: m.title, unit: m.unit, definition: m.definition, availability: availability, samples: values)
        }
    }
}
