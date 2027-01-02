import CoreMotion
import Foundation
import Testing
@testable import Readout

/// The readings worked out from others: the sun, vertical speed, vibration, and what iOS makes
/// of the phone's movement (R-89).
@Suite("Readings worked out from others")
struct NewReadingTests {
    private func date(_ text: String) throws -> Date {
        try Date(text, strategy: .iso8601)
    }

    @Test("The sun is overhead at the equator at noon on the equinox")
    func equinox() throws {
        // The equinox of March 2026 fell at 14:46 UTC, when it was solar noon near 40° W.
        let sun = SunPosition.direction(at: try date("2026-03-20T14:46:00Z"), latitude: 0, longitude: -39.6)
        #expect(sun.elevation > 89)
    }

    @Test("At midsummer noon the sun stands as high as geometry says, due south")
    func solstice() throws {
        // Greenwich, 21 June: 90 − 51.48 + 23.44 = 61.96°. Solar noon is about 12:02 UTC.
        let sun = SunPosition.direction(at: try date("2026-06-21T12:02:00Z"), latitude: 51.48, longitude: 0)
        #expect(abs(sun.elevation - 61.96) < 0.1)
        #expect(abs(sun.azimuth - 180) < 1.5)
    }

    @Test("It rises in the east, sets in the west and is below the horizon at night")
    func dailyPath() throws {
        let morning = SunPosition.direction(at: try date("2026-03-20T08:00:00Z"), latitude: 51.48, longitude: 0)
        let evening = SunPosition.direction(at: try date("2026-03-20T16:00:00Z"), latitude: 51.48, longitude: 0)
        let night = SunPosition.direction(at: try date("2026-03-20T00:00:00Z"), latitude: 51.48, longitude: 0)
        #expect((90...180).contains(morning.azimuth) && morning.elevation > 0)
        #expect((180...270).contains(evening.azimuth) && evening.elevation > 0)
        #expect(night.elevation < -30)
        // In the south of the world it crosses the northern sky.
        let sydney = SunPosition.direction(at: try date("2026-06-21T02:00:00Z"), latitude: -33.87, longitude: 151.2)
        #expect(sydney.azimuth < 10 || sydney.azimuth > 350)
    }

    @Test("A steady climb reads as its rate, and only once there is enough of it")
    func rate() throws {
        let start = Date.now
        var window = RollingWindow(length: 10)
        window.add(0, at: start)
        window.add(1.5, at: start.addingTimeInterval(1))
        #expect(window.rate == nil)
        for second in 2...60 { window.add(Double(second) * 1.5, at: start.addingTimeInterval(Double(second))) }
        #expect(abs(try #require(window.rate) - 1.5) < 0.001)
        // Stopped: the last ten seconds are level, whatever came before.
        for second in 61...75 { window.add(90, at: start.addingTimeInterval(Double(second))) }
        #expect(abs(try #require(window.rate)) < 0.001)
    }

    @Test("Vibration is the strength of a shake, whichever way it goes")
    func strength() throws {
        var window = RollingWindow(length: 2)
        for index in 0..<20 {
            window.add(index.isMultiple(of: 2) ? 0.1 : -0.1, at: Date(timeIntervalSinceReferenceDate: Double(index) / 10))
        }
        #expect(abs(try #require(window.strength) - 0.1) < 0.000_1)
        window.add(.nan, at: Date(timeIntervalSinceReferenceDate: 2))
        #expect(window.strength?.isFinite == true)
        window.removeAll()
        #expect(window.strength == nil && window.rate == nil)
    }

    @Test("Core Motion's activity arrives off the main thread without stopping the app")
    func movementHandler() async {
        let movement = await withCheckedContinuation { continuation in
            let handler = Carried(MovementProvider.handler { movement in
                MainActor.assertIsolated()
                continuation.resume(returning: movement)
            })
            DispatchQueue.global().async { handler.block(StoppedTrain()) }
        }
        #expect(movement == .vehicle, "still and in a vehicle at once is a vehicle")
    }

    @Test("Temperature follows the region, and Britain is not given Fahrenheit")
    func temperatureUnits() {
        #expect(!UnitSystem.automatic.usesFahrenheit(for: Locale(identifier: "en_GB")))
        #expect(!UnitSystem.automatic.usesFahrenheit(for: Locale(identifier: "de_CH")))
        #expect(UnitSystem.automatic.usesFahrenheit(for: Locale(identifier: "en_US")))
        #expect(UnitSystem.imperial.usesFahrenheit())
        #expect(!UnitSystem.metric.usesFahrenheit())
        let freezing = ValueFormatting.format(0, unit: .temperature, units: DisplayUnits(usesFahrenheit: true))
        #expect(freezing.spoken == "32 °F")
        #expect(ValueFormatting.format(-3.4, unit: .temperature, units: .metricDefault).spoken == "-3 °C")
    }

    @Test("A degree sign stays with its number, and other units stand apart")
    func degreeSigns() {
        let angle = ValueFormatting.format(52, unit: .angle, units: .metricDefault)
        #expect(angle.spoken == "52.0°")
        #expect(angle.joined == ValueFormatting.Formatted(text: "52.0°", symbol: ""))
        #expect(ValueFormatting.format(3, unit: .length, units: .metricDefault).spoken == "3.0 m")
        // No value has no unit: not "— °C".
        #expect(ValueFormatting.format(.nan, unit: .temperature, units: .metricDefault).spoken == "—")
        #expect(ValueFormatting.format(.nan, unit: .angle, units: .metricDefault).joined.text == "—")
    }

    @Test("A journey's length is in the unit anybody would say it in")
    func journeyLengths() {
        #expect(ValueFormatting.length(ofJourney: 23.4, units: .metricDefault).spoken == "23 m")
        #expect(ValueFormatting.length(ofJourney: 5_870, units: .metricDefault).spoken == "5.87 km")
        var imperial = DisplayUnits.metricDefault
        imperial.system = .imperial
        #expect(ValueFormatting.length(ofJourney: 100, units: imperial).spoken == "328 ft")
        #expect(ValueFormatting.length(ofJourney: 5_870, units: imperial).spoken == "3.65 mi")
    }

    @Test("A chart holds only what shares a scale")
    func chartedChannels() {
        #expect(ReadingCatalog.descriptor(.sun).chartedChannels == [0])
        #expect(ReadingCatalog.descriptor(.sun).chartCaption == "Height")
        #expect(ReadingCatalog.descriptor(.orientation).chartedChannels == [0, 1, 2])
        #expect(ReadingCatalog.descriptor(.airPressure).chartCaption == nil)
        for descriptor in ReadingCatalog.all where descriptor.isChartable {
            #expect(!descriptor.chartedChannels.isEmpty, "\(descriptor.name) has nothing to chart")
        }
    }

    @Test("A table and a smooth train are not the same vibration")
    func vibrationScale() throws {
        let scale = try #require(ReadingCatalog.descriptor(.vibration).comparisons)
        #expect(scale.position(of: 0.001) == 0)
        #expect(scale.position(of: 0.003) > 0.1)
        #expect(scale.nearest(to: 0.003)?.label == "Solid table")
        #expect(scale.nearest(to: 0.01) == nil)
        #expect(scale.placement(of: 0.01) == "Between these")
        #expect(scale.placement(of: 0.001) == "Below all of these")
        #expect(scale.placement(of: 0.9) == "Above all of these")
        #expect(scale.placement(of: .nan) == "Nothing to compare yet")
    }

    @Test("A reading that needs two permissions names both")
    func permissions() {
        #expect(ReadingCatalog.descriptor(.airTemperature).permissions == [.motionFitness, .locationWhenInUse])
        #expect(ReadingCatalog.descriptor(.vibration).permissions.isEmpty)
    }
}

private struct Carried<Block>: @unchecked Sendable {
    let block: Block
    init(_ block: Block) { self.block = block }
}

private final class StoppedTrain: CMMotionActivity {
    override var stationary: Bool { true }
    override var automotive: Bool { true }
    override var cycling: Bool { false }
    override var running: Bool { false }
    override var walking: Bool { false }
}
