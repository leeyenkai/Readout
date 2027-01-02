import Foundation
import Testing
@testable import Readout

/// The live chart's vertical scale, which widens at once and narrows only once the data has
/// settled (R-25).
@Suite("Chart scale")
struct ChartScaleTests {
    private let start = Date(timeIntervalSince1970: 0)

    @Test("Gridlines land on round values", arguments: [
        (0.13, 0.1), (0.3, 0.25), (0.7, 0.5), (1.8, 2.0), (4, 5), (12, 10), (230, 250),
    ])
    func niceSteps(rough: Double, expected: Double) {
        #expect(abs(ChartScale.niceStep(for: rough) - expected) < 0.000_1)
    }

    @Test("The band covers the data with room to spare, on round values")
    func niceDomain() {
        let domain = ChartScale.niceDomain(lowest: 1_011.3, highest: 1_014.8)
        #expect(domain.lowerBound <= 1_011.3 && domain.upperBound >= 1_014.8)
        #expect(domain.lowerBound.truncatingRemainder(dividingBy: 0.5) == 0)
        // A steady reading still gets a band to be drawn in.
        let flat = ChartScale.niceDomain(lowest: 5, highest: 5)
        #expect(flat.lowerBound < 5 && flat.upperBound > 5)
    }

    @Test("A new extreme widens the scale straight away")
    func widensAtOnce() {
        var scale = ChartScale()
        let first = scale.update(lowest: 0, highest: 1, at: start)
        let wider = scale.update(lowest: 0, highest: 5, at: start.addingTimeInterval(0.1))
        #expect(wider.upperBound >= 5)
        #expect(wider.lowerBound <= first.lowerBound)
    }

    @Test("It narrows only once the data has sat in a smaller band for a while")
    func narrowsPatiently() {
        var scale = ChartScale()
        let wide = scale.update(lowest: -10, highest: 10, at: start)
        let soon = scale.update(lowest: -1, highest: 1, at: start.addingTimeInterval(0.5))
        #expect(soon == wide)
        let still = scale.update(lowest: -1, highest: 1, at: start.addingTimeInterval(1.5))
        #expect(still == wide)
        let later = scale.update(lowest: -1, highest: 1, at: start.addingTimeInterval(2.6))
        #expect(later.upperBound - later.lowerBound < wide.upperBound - wide.lowerBound)
    }

    @Test("Data that comes back out of the narrow band starts the wait again")
    func waitRestarts() {
        var scale = ChartScale()
        let wide = scale.update(lowest: -10, highest: 10, at: start)
        scale.update(lowest: -1, highest: 1, at: start.addingTimeInterval(1))
        scale.update(lowest: -9, highest: 9, at: start.addingTimeInterval(1.5))
        let after = scale.update(lowest: -1, highest: 1, at: start.addingTimeInterval(3.2))
        #expect(after == wide)
    }

    @Test("A recording's time axis is marked at steps on the clock")
    func timeSteps() {
        #expect(ChartScale.timeStep(for: 1_500) == 300)
        #expect(ChartScale.timeStep(for: 60) == 15)
        #expect(ChartScale.timeStep(for: 3 * 3_600) == 3_600)
        #expect(ChartScale.timeStep(for: 0) == 1)
        for length in [7.0, 95, 800, 5_000, 40_000, 200_000] {
            #expect(length / ChartScale.timeStep(for: length) <= 5)
        }
    }

    @Test("Decimal places go once the gridlines are whole units apart")
    func axisDigits() {
        #expect(ChartScale.digits(1, over: 1_400) == 0)
        #expect(ChartScale.digits(1, over: 4) == 1)
        // A temperature to the degree, over a band of two.
        #expect(ChartScale.digits(0, over: 2) == 1)
        // A barometer at rest: gridlines 0.02 hPa apart cannot all be labelled 1,013.2.
        #expect(ChartScale.digits(1, over: 0.08) == 2)
        #expect(ChartScale.digits(2, over: 0.008) == 3)
        #expect(ChartScale.digits(1, over: 0) == 1)
    }

    @Test("A chart does not zoom in past what the reading is shown to")
    func leastBand() {
        let sun = ChartScale.widened(lowest: 20.533, highest: 20.538, digits: 1)
        #expect(abs(sun.highest - sun.lowest - 0.2) < 1e-9)
        #expect(sun.lowest < 20.533 && sun.highest > 20.538)
        #expect(ChartScale.widened(lowest: 10, highest: 14, digits: 1) == (10, 14))
        // A reading that never moved still has room above and below it.
        #expect(ChartScale.widened(lowest: 72, highest: 72, digits: 0) == (71, 73))
    }
}
