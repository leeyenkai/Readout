import Foundation
import Testing
@testable import Readout

/// Temperature from a climb, checked against an atmosphere whose temperature is known (R-88).
@Suite("Air temperature from a climb")
struct AirColumnTests {
    /// Levels from the simulated railway, whose air is exactly 12 °C at the bottom.
    private func levels(
        upTo duration: TimeInterval,
        heightError: (Double) -> Double = { _ in 0 },
        accuracy: Double = 4
    ) -> [AirColumn.Level] {
        stride(from: 0, through: duration, by: 5).map { time in
            let moment = MockJourney.moment(at: time)
            return AirColumn.Level(
                time: time, pressure: moment.pressure,
                altitude: moment.altitude + heightError(time), accuracy: accuracy
            )
        }
    }

    @Test("A full climb gives the temperature back, at the top and at the bottom")
    func recoversTheTemperature() throws {
        let estimate = try #require(AirColumn.estimate(from: levels(upTo: MockJourney.ascent)))
        for time in [0, MockJourney.ascent / 2, MockJourney.ascent] {
            let moment = MockJourney.moment(at: time)
            // The simulated air is dry and the sum allows for middling humidity, so it reads a
            // little cold. It should be less than a degree.
            #expect(abs(estimate.temperature(at: moment.altitude) - moment.temperature) < 1.2)
        }
        #expect(estimate.uncertainty < 3)
    }

    @Test("GPS heights that wander keep the answer within twice the error it admits to")
    func wanderingHeights() throws {
        for phase in stride(from: 0.0, to: 6, by: 0.5) {
            let estimate = try #require(AirColumn.estimate(
                from: levels(upTo: MockJourney.ascent, heightError: { 6 * sin($0 / 70 + phase) + 3 * cos($0 / 210) })
            ))
            let top = MockJourney.moment(at: MockJourney.ascent)
            let error = abs(estimate.temperature(at: top.altitude) - top.temperature)
            #expect(error < 2 * estimate.uncertainty(at: top.altitude))
        }
    }

    @Test("Yesterday's mountain is forgotten, and so is a future one after the clock goes back")
    func forgets() {
        var column = AirColumn()
        levels(upTo: MockJourney.ascent).forEach { column.add($0) }
        #expect(column.estimate != nil)
        column.forget(before: MockJourney.ascent + 60)
        #expect(column.estimate != nil)
        var nextDay = column
        nextDay.forget(before: 86_400)
        #expect(nextDay.estimate == nil)
        column.forget(before: -3_600)
        #expect(column.levels.isEmpty)
    }

    @Test("Nothing is claimed on the flat, or after a small hill")
    func needsAClimb() {
        let flat = stride(from: 0.0, to: 1_800, by: 5).map {
            AirColumn.Level(time: $0, pressure: 1_000, altitude: 100 + 4 * sin($0 / 60), accuracy: 4)
        }
        #expect(AirColumn.estimate(from: flat) == nil)
        let smallHill = levels(upTo: MockJourney.ascent).filter { $0.altitude < MockJourney.bottom + 80 }
        #expect(smallHill.count > 12)
        #expect(AirColumn.estimate(from: smallHill) == nil)
        #expect(AirColumn.estimate(from: []) == nil)
    }

    @Test("An aircraft cabin, whose pressure is not that of its height, gives no answer")
    func pressurisedCabin() {
        let cabin = stride(from: 0.0, to: 1_500, by: 5).map { time in
            AirColumn.Level(time: time, pressure: 1_013 - time * 0.16, altitude: time * 7, accuracy: 5)
        }
        #expect(AirColumn.estimate(from: cabin) == nil)
    }

    @Test("One wild fix out of a tunnel does not change the answer much")
    func wildFix() throws {
        let clean = try #require(AirColumn.estimate(from: levels(upTo: MockJourney.ascent)))
        let wild = try #require(AirColumn.estimate(
            from: levels(upTo: MockJourney.ascent, heightError: { $0 == 700 ? 150 : 0 })
        ))
        #expect(abs(clean.temperature - wild.temperature) < 0.3)
    }

    @Test("Levels are spaced out, old ones are let go, and nonsense is refused")
    func levelsHeld() {
        var column = AirColumn()
        for second in 0..<20 {
            column.add(AirColumn.Level(time: Double(second), pressure: 900, altitude: 1_000, accuracy: 5))
        }
        #expect(column.levels.count == 4)
        column.add(AirColumn.Level(time: 100, pressure: 900, altitude: .nan, accuracy: 5))
        column.add(AirColumn.Level(time: 100, pressure: 900, altitude: 1_000, accuracy: -1))
        #expect(column.levels.count == 4)
        column.add(AirColumn.Level(time: 20_000, pressure: 900, altitude: 1_000, accuracy: 5))
        #expect(column.levels.count == 1)
    }

    @MainActor
    @Test("The provider pairs a late batch of fixes with the pressures of their own moments")
    func provider() throws {
        let provider = AirTemperatureProvider()
        var latest: SensorSample?
        provider.output = { _, sample in latest = sample }
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        provider.consume(.gpsAltitude, SensorSample(time: start, values: [1_000]))
        #expect(latest == nil, "nothing before it has been started")

        provider.start(.airTemperature, rate: .standard)
        // Two minutes at a time: all the pressures, and only then the fixes.
        for batch in stride(from: 0.0, to: MockJourney.ascent, by: 120) {
            let times = stride(from: batch, to: batch + 120, by: 1)
            for time in times {
                provider.consume(.airPressure, SensorSample(
                    time: start.addingTimeInterval(time), values: [MockJourney.moment(at: time).pressure]
                ))
            }
            for time in times {
                let at = start.addingTimeInterval(time)
                provider.consume(.gpsAltitude, SensorSample(time: at, values: [MockJourney.moment(at: time).altitude]))
                provider.consume(.locationAccuracy, SensorSample(time: at, values: [5, 4]))
            }
            if batch == 0 {
                let early = try #require(latest)
                #expect(early.value(0)?.isNaN == true)
                #expect(early.note?.contains("Needs a climb") == true)
            }
        }
        let top = MockJourney.moment(at: MockJourney.ascent)
        let value = try #require(latest?.value(0))
        #expect(abs(value - top.temperature) < 1.5)
        #expect(latest?.note?.contains("Give or take") == true)
    }

    @MainActor
    @Test("Running air temperature runs what it is worked out from, and stopping it stops them")
    func hubRunsTheInputs() {
        let hub = SensorHub(settings: AppSettings(defaults: throwawayDefaults()))
        let lease = hub.activate(.airTemperature)
        #expect(AirTemperatureProvider.inputs.allSatisfy(hub.isActive))

        // In the background, a recording of it keeps them too (R-82).
        hub.suspend(keeping: [.airTemperature])
        #expect(AirTemperatureProvider.inputs.allSatisfy(hub.isActive))
        hub.resume()

        // One of them in use elsewhere is left running.
        let other = hub.activate(.airPressure)
        hub.release(lease)
        #expect(hub.isActive(.airPressure))
        #expect(!hub.isActive(.gpsAltitude) && !hub.isActive(.locationAccuracy))
        hub.release(other)
        #expect(!hub.isActive(.airPressure))
    }
}
