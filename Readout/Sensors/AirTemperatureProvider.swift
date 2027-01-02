import Foundation

/// Air temperature, from two readings other providers deliver (R-88).
///
/// The one provider with no framework behind it. `SensorHub` runs its `inputs` for as long as
/// it runs and passes it what they say; `AirColumn` does the working out.
@MainActor
final class AirTemperatureProvider: SensorProvider {
    /// What the hub has to keep running for this to have anything to go on. Accuracy is one
    /// of them because how wrong the height may be decides whether there is an answer at all.
    nonisolated static let inputs: [ReadingID] = [.airPressure, .gpsAltitude, .locationAccuracy]

    let readings: Set<ReadingID> = [.airTemperature]
    var output: ((ReadingID, SensorSample) -> Void)?

    private var isActive = false
    /// Kept when the reading stops, so leaving the screen halfway up a mountain does not throw
    /// the climb away. Levels too old to use drop out by themselves.
    private var column = AirColumn()
    /// Recent pressures, to match each fix with the one measured at the same moment: in the
    /// background, fixes arrive in batches, well after the pressures that belong to them.
    private var pressures: [SensorSample] = []
    private var accuracy: SensorSample?

    /// Further apart than this, a pressure and a height are not of the same place.
    private static let tolerance: TimeInterval = 3
    private static let heldPressures = 300

    func isSupported(_ reading: ReadingID) -> Bool { reading == .airTemperature }

    func start(_ reading: ReadingID, rate: ActivationRate) {
        isActive = true
    }

    func stop(_ reading: ReadingID) {
        isActive = false
        pressures = []
        accuracy = nil
    }

    /// Takes a sample of one of the `inputs`. Anything else is ignored.
    func consume(_ reading: ReadingID, _ sample: SensorSample) {
        guard isActive else { return }
        switch reading {
        case .airPressure:
            pressures.append(sample)
            if pressures.count > Self.heldPressures { pressures.removeFirst() }
        case .locationAccuracy:
            accuracy = sample
        case .gpsAltitude:
            add(height: sample)
        default:
            break
        }
    }

    private func add(height: SensorSample) {
        guard let altitude = height.value(0), altitude.isFinite else {
            publish(at: height.time, altitude: nil)
            return
        }
        if let vertical = accuracy?.value(1), vertical.isFinite, let pressure = pressure(at: height.time) {
            column.add(AirColumn.Level(
                time: height.time.timeIntervalSinceReferenceDate,
                pressure: pressure,
                altitude: altitude,
                accuracy: vertical
            ))
        }
        publish(at: height.time, altitude: altitude)
    }

    private func pressure(at time: Date) -> Double? {
        let nearest = pressures.min {
            abs($0.time.timeIntervalSince(time)) < abs($1.time.timeIntervalSince(time))
        }
        guard let nearest, abs(nearest.time.timeIntervalSince(time)) <= Self.tolerance else { return nil }
        return nearest.value(0)
    }

    private func publish(at time: Date, altitude: Double?) {
        column.forget(before: time.timeIntervalSinceReferenceDate)
        guard let altitude, let estimate = column.estimate,
              estimate.uncertainty(at: altitude) <= AirColumn.worstUncertainty
        else {
            output?(.airTemperature, SensorSample(time: time, values: [.nan], note: pendingNote))
            return
        }
        let uncertainty = estimate.uncertainty(at: altitude)
        output?(.airTemperature, SensorSample(
            time: time,
            values: [estimate.temperature(at: altitude)],
            // In both scales, because a note is not converted the way a value is.
            note: "Give or take \(Int(uncertainty.rounded(.up))) °C (\(Int((uncertainty * 1.8).rounded(.up))) °F)"
        ))
    }

    private var pendingNote: String {
        let climbed = Int(column.climb.rounded())
        // How much it takes depends on how steady GPS is and how long the climb lasts, so no
        // exact figure is promised.
        if climbed >= 300 { return "Not certain enough yet — \(climbed) m so far, keep going" }
        let needed = "Needs a climb or descent of 300 to 600 m"
        return climbed < 20 ? needed : "\(needed) — \(climbed) m so far"
    }
}
