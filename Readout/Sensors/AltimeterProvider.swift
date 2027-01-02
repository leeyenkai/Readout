import CoreMotion
import Foundation

/// Air pressure and the change in altitude since this reading started (SPEC §3, readings 6
/// and 7), and what follows from them: vertical speed and the oxygen in the air (R-89).
@MainActor
final class AltimeterProvider: SensorProvider {
    let readings: Set<ReadingID> = [.airPressure, .relativeAltitude, .verticalSpeed, .oxygen]
    var output: ((ReadingID, SensorSample) -> Void)?

    private let altimeter = CMAltimeter()
    private var active: Set<ReadingID> = []
    /// Long enough to smooth out the barometer's own flicker, short enough to feel live.
    private var heights = RollingWindow(length: 10)

    /// Average pressure at sea level, in hectopascal.
    nonisolated static let seaLevelPressure = 1_013.25

    func isSupported(_ reading: ReadingID) -> Bool {
        CMAltimeter.isRelativeAltitudeAvailable()
    }

    func start(_ reading: ReadingID, rate: ActivationRate) {
        guard isSupported(reading) else { return }
        let wasIdle = active.isEmpty
        active.insert(reading)
        guard wasIdle else { return }
        altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, _ in
            guard let data else { return }
            MainActor.assumeIsolated {
                self?.publish(data)
            }
        }
    }

    func stop(_ reading: ReadingID) {
        active.remove(reading)
        if active.isEmpty {
            altimeter.stopRelativeAltitudeUpdates()
            // The next start measures from a new zero, which is not a climb from this one.
            heights.removeAll()
        }
    }

    private func publish(_ data: CMAltitudeData) {
        let time = SensorClock.date(timestamp: data.timestamp)
        if active.contains(.airPressure) {
            // Core Motion reports kilopascal; the spec shows hectopascal.
            output?(.airPressure, SensorSample(time: time, values: [data.pressure.doubleValue * 10]))
        }
        if active.contains(.relativeAltitude) {
            output?(.relativeAltitude, SensorSample(
                time: time,
                values: [data.relativeAltitude.doubleValue],
                note: "Since this reading started"
            ))
        }
        heights.add(data.relativeAltitude.doubleValue, at: time)
        if active.contains(.verticalSpeed) {
            output?(.verticalSpeed, SensorSample(
                time: time,
                values: [heights.rate ?? .nan],
                note: heights.rate == nil ? "Settling" : nil
            ))
        }
        if active.contains(.oxygen) {
            output?(.oxygen, SensorSample(
                time: time,
                values: [data.pressure.doubleValue * 10 / Self.seaLevelPressure * 100],
                note: "Compared with sea level"
            ))
        }
    }
}
