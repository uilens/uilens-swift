import Testing
import UILensProfile

@Suite("Distribution") struct DistributionTests {
    // Reference values: numpy.percentile([1..10], [50, 95]) and numpy.std(ddof=1).
    @Test func matchesNumPy() throws {
        let d = try #require(Distribution((1...10).map(Double.init).reversed()))
        #expect(d.p50 == 5.5)
        #expect(abs(d.p95 - 9.55) < 1e-12)
        #expect(abs((d.standardDeviation ?? 0) - 3.0276503540974917) < 1e-12)
        #expect((d.min, d.max, d.mean) == (1, 10, 5.5))
    }
    @Test func oneSampleHasNoSpread() throws {
        let d = try #require(Distribution([4]))
        #expect((d.p50, d.p95) == (4, 4))
        #expect(d.standardDeviation == nil)
    }
    @Test func noSamplesIsNotZero() { #expect(Distribution([]) == nil) }
}
