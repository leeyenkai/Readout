import Foundation
import Testing
@testable import Readout

/// Putting a recording's files back together as a journey, and what is drawn from it (R-90).
@Suite("Journeys")
struct JourneyTests {
    /// A recording of the simulated railway, once a second.
    private func recording(
        _ times: [Double] = Array(stride(from: 0, through: MockJourney.ascent, by: 1)),
        leavingOut: Set<ReadingID> = []
    ) -> [ReadingID: RecordedSeries] {
        let moments = times.map(MockJourney.moment)
        var series: [ReadingID: RecordedSeries] = [
            .coordinates: RecordedSeries(elapsed: times, channels: [moments.map(\.latitude), moments.map(\.longitude)]),
            .gpsAltitude: RecordedSeries(elapsed: times, channels: [moments.map(\.altitude)]),
            .airPressure: RecordedSeries(elapsed: times, channels: [moments.map(\.pressure)]),
            .speed: RecordedSeries(elapsed: times, channels: [moments.map(\.speed)]),
            .locationAccuracy: RecordedSeries(
                elapsed: times, channels: [times.map { _ in 5.0 }, times.map { _ in 4.0 }]
            ),
        ]
        leavingOut.forEach { series[$0] = nil }
        return series
    }

    @Test("Every position carries what the other readings said there")
    func joinsTheReadings() throws {
        let journey = JourneyBuilder.journey(from: recording())
        #expect(journey.points.count == Int(MockJourney.ascent) + 1)
        let middle = try #require(journey.point(atElapsed: 750))
        let truth = MockJourney.moment(at: 750)
        #expect(abs(try #require(middle.values[.gpsAltitude]) - truth.altitude) < 0.01)
        #expect(abs(try #require(middle.values[.airPressure]) - truth.pressure) < 0.01)
        #expect(journey.availableMetrics.first == .gpsAltitude)
        #expect(!journey.availableMetrics.contains(.light))
        #expect(abs(journey.distance - RoutePlot.distance(journey.route)) < 0.001)
    }

    @Test("Temperature is worked out for the whole way, the first metres included")
    func temperatureFromTheStart() throws {
        let journey = JourneyBuilder.journey(from: recording())
        for time in [0.0, 400, 1_500] {
            let value = try #require(journey.point(atElapsed: time)?.values[.airTemperature])
            #expect(abs(value - MockJourney.moment(at: time).temperature) < 1.5)
        }
        #expect(journey.temperatureUncertainty != nil)
        #expect(JourneyBuilder.journey(from: recording(leavingOut: [.airPressure])).temperatureUncertainty == nil)
        // An older recording, from before accuracy was worth ticking, still has one.
        #expect(JourneyBuilder.journey(from: recording(leavingOut: [.locationAccuracy])).temperatureUncertainty != nil)
    }

    @Test("A tunnel is a gap in the line, and the readings in it are not invented")
    func tunnel() {
        let times = Array(stride(from: 0.0, through: 600, by: 1)) + Array(stride(from: 900.0, through: 1_500, by: 1))
        let journey = JourneyBuilder.journey(from: recording(times))
        #expect(journey.points.filter(\.followsGap).map(\.elapsed) == [900])
        let gaps = journey.stretches(colouredBy: .gpsAltitude).filter(\.isGap)
        #expect(gaps.count == 1)
        #expect(gaps.first?.level == nil)
        #expect(journey.runs == [0...600, 601...1_201])
        let track = JourneyBuilder.Track(RecordedSeries(elapsed: times, channels: [times]), channel: 0)
        #expect(track.value(at: 750) == nil)
        #expect(track.value(at: 300.5) == 300.5)
    }

    @Test("A first fix that is only a guess is left out")
    func badFirstFix() {
        var series = recording()
        series[.locationAccuracy]?.channels[0][0] = 1_400
        series[.coordinates]?.channels[0][0] = 47.5
        let journey = JourneyBuilder.journey(from: series)
        #expect(journey.points.first.map { $0.fix.latitude < 47 } == true)
    }

    @Test("Where every position is a guess, the guesses are drawn rather than nothing")
    func allFixesPoor() {
        var series = recording()
        let count = series[.coordinates]?.elapsed.count ?? 0
        series[.locationAccuracy]?.channels[0] = Array(repeating: 1_500, count: count)
        #expect(JourneyBuilder.journey(from: series).points.count == count)
        // One good one among them is a dot, which is no more use.
        series[.locationAccuracy]?.channels[0][40] = 5
        #expect(JourneyBuilder.journey(from: series).points.count == count)
    }

    @Test("A long journey is drawn thinned and added up whole")
    func longJourney() throws {
        // Three hours of zigzag, which every second position would draw as a straight line,
        // with one fast second in it.
        let times = Array(stride(from: 0.0, to: 10_800, by: 1))
        let zigzag = times.enumerated().map { 47 + ($0.offset % 2 == 0 ? 0 : 0.0002) }
        var speeds = Array(repeating: 10.0, count: times.count)
        speeds[5_001] = 42
        let coordinates = RecordedSeries(elapsed: times, channels: [zigzag, times.map { 8 + $0 * 0.00001 }])
        let journey = JourneyBuilder.journey(from: [
            .coordinates: coordinates, .speed: RecordedSeries(elapsed: times, channels: [speeds]),
        ])
        #expect(journey.points.count <= JourneyBuilder.drawnPositions + 1)
        #expect(journey.points.last?.elapsed == 10_799)
        #expect(abs(journey.distance - RoutePlot.distance(coordinates.coordinates(limit: .max))) < 1)
        #expect(journey.summary.topSpeed == 42)
        #expect(journey.summary.distance == journey.distance)
    }

    @Test("A height and speed from a position that is a guess are left out of the totals")
    func guessedTotals() {
        var series = recording()
        series[.locationAccuracy]?.channels[0][0] = 1_400
        series[.gpsAltitude]?.channels[0][0] = 9_000
        series[.speed]?.channels[0][0] = 300
        let summary = JourneyBuilder.journey(from: series).summary
        #expect(summary.highest.map { $0 < 4_000 } == true)
        #expect(summary.topSpeed.map { $0 < 100 } == true)
    }

    @Test("Climbing comes from the barometer, so a flat trip with wandering GPS climbs nothing")
    func flatTrip() throws {
        let times = Array(stride(from: 0.0, to: 3_600, by: 1))
        let series: [ReadingID: RecordedSeries] = [
            .coordinates: RecordedSeries(elapsed: times, channels: [times.map { 47 + $0 * 0.0001 }, times.map { _ in 8 }]),
            .gpsAltitude: RecordedSeries(elapsed: times, channels: [times.map { 400 + 14 * sin($0 / 200) }]),
            .airPressure: RecordedSeries(elapsed: times, channels: [times.map { _ in 966 }]),
        ]
        #expect(JourneyBuilder.journey(from: series).summary.climbed == 0)
        #expect(Journey.suggestedReadings.contains(.relativeAltitude))
        // Without relative altitude, pressure still says how far a real climb went.
        let climb = try #require(JourneyBuilder.journey(from: recording()).summary.climbed)
        let truth = MockJourney.moment(at: MockJourney.ascent).altitude - MockJourney.bottom
        #expect(abs(climb - truth) < truth * 0.06)
    }

    @Test("A temperature logged on the way stands where working it out again has no answer")
    func keepsLoggedTemperature() throws {
        // Up in the first 25 minutes, then hours on the level.
        let times = Array(stride(from: 0.0, to: 14_400, by: 2))
        var series = recording(times.map { min($0, MockJourney.ascent) })
        for reading in series.keys { series[reading]?.elapsed = times }
        series[.airTemperature] = RecordedSeries(elapsed: times, channels: [times.map { _ in 7 }])
        let journey = JourneyBuilder.journey(from: series)
        #expect(journey.point(atElapsed: 14_000)?.values[.airTemperature] == 7)
    }

    @Test("The key of a growing journey never offers less than nothing")
    func growingScale() throws {
        let journey = JourneyBuilder.journey(from: recording())
        let speeds = try #require(journey.shadeRange(of: .speed, isGrowing: true))
        #expect(speeds.lowerBound == 0)
        #expect(speeds.upperBound >= (journey.range(of: .speed)?.upperBound ?? .infinity))
    }

    @Test("Stepping along goes from one end to the other, and stops there")
    func stepping() {
        let journey = JourneyBuilder.journey(from: recording())
        #expect(journey.point(steppedFrom: nil, by: 0.05)?.elapsed == 75)
        #expect(journey.point(steppedFrom: nil, by: -0.05)?.elapsed == 1_425)
        #expect(journey.point(steppedFrom: journey.points.last, by: 0.05) == journey.points.last)
        #expect(Journey.empty.point(steppedFrom: nil, by: 0.05) == nil)
    }

    @Test("Stretches join up, cover the route, and stay few enough to draw")
    func stretches() throws {
        let journey = JourneyBuilder.journey(from: recording())
        for metric in [ReadingID.gpsAltitude, .speed, nil] {
            let stretches = journey.stretches(colouredBy: metric)
            #expect(stretches.first?.range.lowerBound == 0)
            #expect(stretches.last?.range.upperBound == journey.points.count - 1)
            for (one, next) in zip(stretches, stretches.dropFirst()) {
                #expect(one.range.upperBound == next.range.lowerBound)
            }
            #expect(stretches.count <= 251)
        }
        let heights = journey.stretches(colouredBy: .gpsAltitude).compactMap(\.level)
        #expect(heights.min() == 0 && heights.max() == 1)
        #expect(journey.stretches(colouredBy: nil).count == 1)
        #expect(Journey.empty.stretches(colouredBy: nil).isEmpty)
    }

    @Test("While a journey grows, only its last stretch changes")
    func growingStretches() throws {
        let times = Array(stride(from: 0.0, through: 1_500, by: 1))
        let whole = JourneyBuilder.journey(from: recording(times))
        var changed = 0
        for count in 401..<460 {
            let before = Journey(points: Array(whole.points.prefix(count)))
                .stretches(colouredBy: .gpsAltitude, isGrowing: true)
            let after = Journey(points: Array(whole.points.prefix(count + 1)))
                .stretches(colouredBy: .gpsAltitude, isGrowing: true)
            #expect(after.last?.range.upperBound == count)
            if before.dropLast() != after.prefix(before.count - 1) { changed += 1 }
        }
        // The scale moves on to rounder figures now and then, and everything with it: a few
        // times in this minute, and not every second of it.
        #expect(changed <= 5)
    }

    @Test("The marker lands on the nearest point, by time, by distance and by place")
    func nearest() throws {
        let journey = JourneyBuilder.journey(from: recording())
        #expect(journey.point(atElapsed: 100.4)?.elapsed == 100)
        #expect(journey.point(atElapsed: -5)?.elapsed == 0)
        #expect(journey.point(atElapsed: 9_999)?.elapsed == MockJourney.ascent)
        let half = try #require(journey.point(atDistance: journey.distance / 2))
        #expect(abs(half.distance - journey.distance / 2) < 20)
        let place = MockJourney.moment(at: 600)
        #expect(journey.point(nearLatitude: place.latitude, longitude: place.longitude)?.elapsed == 600)
        #expect(Journey.empty.point(atElapsed: 1) == nil)
        #expect(journey.point(nearLatitude: .nan, longitude: 0) == nil)
    }

    @Test("Climbing is added up without counting the wobble")
    func climbs() {
        let wobble = (0..<500).map { 100 + 4 * sin(Double($0)) }
        #expect(Journey.climbs(wobble, ignoring: 10) == (0, 0))
        let hills = [0.0, 50, 100, 60, 30, 80, 130]
        let total = Journey.climbs(hills, ignoring: 10)
        #expect(total.up == 200 && total.down == 70)
        #expect(Journey.climbs([], ignoring: 3) == (0, 0))
    }

    @Test("The summary is the trip's own")
    func summary() throws {
        let summary = JourneyBuilder.journey(from: recording()).summary
        // From air pressure alone, which the standard atmosphere turns into height to a few
        // per cent.
        #expect(abs(try #require(summary.climbed) - 1_400) < 1_400 * 0.04)
        #expect(abs(try #require(summary.highest) - MockJourney.top) < 30)
        #expect(try #require(summary.topSpeed) > 5)
    }

    @Test("A live journey is thinned as it grows, and its distance never goes backwards")
    func tracker() {
        var tracker = JourneyTracker(limit: 100)
        var longest = 0.0
        for second in 0..<1_500 {
            let moment = MockJourney.moment(at: Double(second))
            // Thirteen minutes in, a tunnel.
            tracker.add(
                elapsed: Double(second) + (second > 800 ? 120 : 0),
                latitude: moment.latitude, longitude: moment.longitude,
                values: [.gpsAltitude: moment.altitude, .speed: .nan]
            )
            #expect(tracker.journey.distance >= longest)
            longest = tracker.journey.distance
            // Thinned or not, the marker is where the phone is.
            if tracker.journey.points.count > 1 {
                #expect(tracker.journey.points.last.map { $0.fix.index >= second - 1 } == true)
            }
        }
        #expect(tracker.count == 1_500)
        #expect(tracker.journey.points.count <= 100)
        #expect(tracker.journey.points.contains { $0.followsGap })
        #expect(tracker.journey.availableMetrics == [.gpsAltitude])
        let whole = (0..<1_500).map { second in
            let moment = MockJourney.moment(at: Double(second))
            return RecordedCoordinate(index: second, elapsed: Double(second), latitude: moment.latitude, longitude: moment.longitude)
        }
        #expect(abs(longest - RoutePlot.distance(whole)) < 200)
    }

    @Test("What a journey is suggested to record carries on with the phone locked")
    func suggestedReadings() {
        #expect(BackgroundRecording.verdict(for: Journey.suggestedReadings, isLocationGranted: true) == .continues)
        #expect(Set(AirTemperatureProvider.inputs).isSubset(of: Journey.suggestedReadings))
        #expect(RecordingNaming.name(when: "Today", readings: Journey.suggestedReadings) == "Today · Journey")
        #expect(RecordingNaming.name(when: "Today", readings: [.coordinates]) == "Today · Coordinates")
    }
}
