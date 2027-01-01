import CoreLocation
import CoreMotion
import Foundation
import SwiftData
import Testing
@testable import Readout

/// What real hardware does that the Simulator's synthetic source never did: leave values out,
/// say nothing for minutes, deliver late, refuse to save. Each of these was a defect found by
/// reading the app against Apple's headers after v0.6.1 crashed on its first real iPhone.
@MainActor
@Suite("Behaviour on real hardware")
struct DeviceBehaviourTests {
    // MARK: - Time

    @Test("A sample that waited is dated when it was measured")
    func lateSample() {
        let now = Date(timeIntervalSince1970: 10_000)
        let measured = SensorClock.date(timestamp: 499.5, uptime: 500, now: now)
        #expect(abs(measured.timeIntervalSince(now) + 0.5) < 0.000_1)
    }

    @Test("A stamp that is not on the expected clock falls back to arrival", arguments: [501.0, 0.0])
    func impossibleStamp(timestamp: Double) {
        let now = Date(timeIntervalSince1970: 10_000)
        #expect(SensorClock.date(timestamp: timestamp, uptime: 500, now: now) == now)
    }

    @Test("Samples held up behind a slow frame are all kept by a 50 Hz recording")
    func burstSurvivesTheGate() {
        var gate = SampleRateGate(interval: 0.02)
        let now = Date(timeIntervalSince1970: 10_000)
        // Half a second of samples, all delivered at once.
        let kept = (0..<25).count { index in
            gate.accepts(SensorClock.date(timestamp: 499.5 + Double(index) * 0.02, uptime: 500, now: now))
        }
        #expect(kept == 25)
    }

    // MARK: - Location

    private func location(horizontal: Double, vertical: Double) -> CLLocation {
        CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 51.5, longitude: -0.1),
            altitude: 0,
            horizontalAccuracy: horizontal,
            verticalAccuracy: vertical,
            timestamp: .now
        )
    }

    @Test("An accuracy Core Location does not know is missing, not minus one metre")
    func negativeAccuracy() throws {
        let provider = LocationProvider()
        var received: [ReadingID: SensorSample] = [:]
        provider.output = { received[$0] = $1 }
        provider.start(.locationAccuracy, rate: .standard)
        provider.start(.coordinates, rate: .standard)
        defer { provider.stopAll() }

        provider.locationManager(CLLocationManager(), didUpdateLocations: [location(horizontal: 65, vertical: -1)])
        let accuracy = try #require(received[.locationAccuracy])
        #expect(accuracy.values[0] == 65)
        #expect(accuracy.values[1].isNaN)
        #expect(received[.coordinates]?.values == [51.5, -0.1])

        provider.locationManager(CLLocationManager(), didUpdateLocations: [location(horizontal: -1, vertical: -1)])
        let coordinates = try #require(received[.coordinates])
        #expect(coordinates.values.contains { !$0.isNaN } == false, "a position with no accuracy is not a position")
    }

    // MARK: - Magnetometer

    @Test("The magnetic field waits for its calibration rather than guessing")
    func magneticCalibration() {
        let field = CMMagneticField(x: 20, y: -10, z: 40)
        let ready = MotionProvider.magneticSample(.init(field: field, accuracy: .high), at: .now)
        #expect(ready.values == [20, -10, 40])
        #expect(ready.note == nil)

        let waiting = MotionProvider.magneticSample(.init(field: field, accuracy: .uncalibrated), at: .now)
        #expect(waiting.values.contains { !$0.isNaN } == false)
        #expect(waiting.note != nil, "it says what will help")
    }

    // MARK: - Readings iOS only reports when they change

    @Test("A battery that is not changing still reports", arguments: [ReadingID.battery, .thermalState, .proximity])
    func quietReading(reading: ReadingID) async throws {
        let provider = DeviceProvider()
        #expect(provider.isSupported(reading))
        var count = 0
        provider.output = { received, _ in if received == reading { count += 1 } }
        provider.start(reading, rate: .standard)
        #expect(count == 1)
        try await Task.sleep(for: .seconds(1.3))
        #expect(count >= 2)

        provider.stop(reading)
        let final = count
        try await Task.sleep(for: .seconds(1.2))
        #expect(count == final, "and stops when nobody is looking")
    }

    // MARK: - Saving

    @Test("A recording the store refuses is kept, and recovered at the next launch")
    func refusedSave() async throws {
        struct Full: Error {}
        let store = RecordingStore(root: throwawayDirectory().appending(path: "Recordings", directoryHint: .isDirectory))
        let schema = Schema([RecordingSession.self])
        let container = try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        )
        let settings = AppSettings(defaults: throwawayDefaults())
        let hub = SensorHub(settings: settings)
        let refusing = RecordingService(
            hub: hub, store: store, context: container.mainContext, settings: settings,
            commit: { _ in throw Full() }
        )
        refusing.start(readings: [.acceleration], rate: .medium)
        try await Task.sleep(for: .seconds(0.8))
        refusing.stop()
        #expect(refusing.failure?.kind == .notListed)
        #expect(refusing.lastSaved == nil)
        let checkpoint = try #require(store.checkpoints().first)
        #expect(checkpoint.tracks.first?.sampleCount ?? 0 > 0, "what is kept describes the whole recording")

        let relaunched = RecordingService(hub: hub, store: store, context: container.mainContext, settings: settings)
        relaunched.reconcileFiles()
        let sessions = try container.mainContext.fetch(FetchDescriptor<RecordingSession>())
        #expect(sessions.map(\.identifier) == [checkpoint.identifier])
        let session = try #require(sessions.first)
        #expect(relaunched.fileURLs(for: session).count == 1, "its file is still there")
    }

    // MARK: - What is shown

    @Test("A tap-to-measure reading shows nothing once it has stopped")
    func onDemandReadingGoesQuiet() async throws {
        let hub = SensorHub(settings: AppSettings(defaults: throwawayDefaults()))
        let lease = hub.activate(.soundLevel)
        try await Task.sleep(for: .seconds(0.3))
        #expect(hub.currentSample(.soundLevel) != nil)
        hub.release(lease)
        #expect(hub.currentSample(.soundLevel) == nil)
        #expect(hub.sample(.soundLevel) != nil)
    }

    @Test("The front camera is given up with the last thing using it")
    func frontCameraIsReturned() {
        let hub = SensorHub(settings: AppSettings(defaults: throwawayDefaults()))
        let meter = hub.activate(.light)
        let recording = hub.activate(.light)
        hub.light.position = .front
        hub.release(meter)
        #expect(hub.light.position == .front, "a recording keeps the camera it started on")
        hub.release(recording)
        #expect(hub.light.position == .back)
    }

    @Test("A locked bearing follows the dial from one north to the other")
    func lockedBearing() {
        let magnetic = CompassMaths.magneticNorth, truth = CompassMaths.trueNorth
        #expect(CompassMaths.bearing(355, from: magnetic, to: truth, declination: 10) == 5)
        #expect(CompassMaths.bearing(5, from: truth, to: magnetic, declination: 10) == 355)
        #expect(CompassMaths.bearing(5, from: truth, to: magnetic, declination: nil) == nil)
        #expect(CompassMaths.bearing(5, from: truth, to: truth, declination: nil) == 5)
    }

    @Test("Just west of north is north", arguments: [0.0, 5, 350, 359])
    func northWraps(heading: Double) {
        let scale = ReadingCatalog.descriptor(.heading).comparisons
        #expect(scale?.nearest(to: heading)?.label == "North")
    }

    @Test("A route across the date line stays in one piece")
    func dateLine() throws {
        let route = [179.999, -179.999].enumerated().map { index, longitude in
            RecordedCoordinate(index: index, elapsed: Double(index), latitude: 0, longitude: longitude)
        }
        let layout = try #require(RoutePlot.layout(route, in: CGSize(width: 300, height: 200)))
        // About 220 metres of ground over 272 points, not most of the way round the Earth.
        #expect(layout.metresPerPoint < 1)
        #expect(layout.points[0].x < layout.points[1].x, "eastwards is still to the right")
    }

    // MARK: - Long charts

    @Test("Five minutes of samples are thinned without losing a spike")
    func thinning() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        let points = (0..<3_000).map { index in
            ChartThinning.Point(time: start.addingTimeInterval(Double(index) * 0.1), value: index == 1_234 ? 9 : sin(Double(index)))
        }
        let thinned = ChartThinning.envelope(points, slice: 2)
        #expect(thinned.count <= 302)
        #expect(thinned.contains { $0.value == 9 })
        let inOrder = zip(thinned, thinned.dropFirst()).allSatisfy { $0.time < $1.time }
        #expect(inOrder)

        // A moment later, what was already drawn has not moved.
        let later = ChartThinning.envelope(Array(points.dropFirst(20)), slice: 2)
        #expect(Array(later.suffix(200)) == Array(thinned.suffix(200)))
    }
}
