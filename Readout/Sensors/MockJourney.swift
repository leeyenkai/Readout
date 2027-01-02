import Foundation

/// A mountain railway that does not exist, for the Simulator's location and barometer (R-71).
///
/// One journey behind all of them rather than a sine wave each, because air temperature is
/// worked out from how pressure and height agree: two readings that had nothing to do with each
/// other would give it nothing to find. The air here is a real atmosphere at a known
/// temperature, which is also what lets the tests check the answer (R-88).
enum MockJourney {
    struct Moment {
        let latitude: Double
        let longitude: Double
        /// Metres above sea level.
        let altitude: Double
        /// Hectopascal.
        let pressure: Double
        /// What the air really is there, in degrees Celsius.
        let temperature: Double
        /// Metres per second, along the ground and upwards.
        let speed: Double
        let climb: Double
        /// Degrees from true north.
        let course: Double
    }

    /// Up in 25 minutes, and down again in as many.
    static let ascent: TimeInterval = 1_500
    static let bottom: Double = 1_600
    static let top: Double = 3_000
    /// At the bottom station, in degrees Celsius.
    static let temperatureAtBottom: Double = 12

    static func moment(at elapsed: TimeInterval) -> Moment {
        let here = place(at: elapsed)
        let step = 0.5
        let before = place(at: elapsed - step)
        let after = place(at: elapsed + step)
        let north = (after.latitude - before.latitude) * RoutePlot.metresPerDegree
        let east = (after.longitude - before.longitude) * RoutePlot.metresPerDegree
            * cos(here.latitude * .pi / 180)
        let temperature = temperatureAtBottom - AirColumn.lapseRate * (here.altitude - bottom)
        return Moment(
            latitude: here.latitude,
            longitude: here.longitude,
            altitude: here.altitude,
            pressure: pressure(at: here.altitude),
            temperature: temperature,
            speed: (north * north + east * east).squareRoot() / (2 * step),
            climb: (after.altitude - before.altitude) / (2 * step),
            course: AngleWrap.fullTurn.normalised(atan2(east, north) * 180 / .pi)
        )
    }

    /// Winding, steeper in the middle, and easing in and out of both stations.
    private static func place(at elapsed: TimeInterval) -> (latitude: Double, longitude: Double, altitude: Double) {
        let along = 0.5 - 0.5 * cos(.pi * elapsed / ascent)
        return (
            latitude: 46.0240 - 0.0400 * along + 0.0030 * sin(along * 15),
            longitude: 7.7480 + 0.0370 * along + 0.0050 * sin(along * 11),
            altitude: bottom + (top - bottom) * (along - 0.02 * sin(along * 4 * .pi))
        )
    }

    /// Dry air cooling steadily with height, integrated exactly.
    private static func pressure(at altitude: Double) -> Double {
        let bottomKelvin = temperatureAtBottom + 273.15
        let ratio = 1 - AirColumn.lapseRate * (altitude - bottom) / bottomKelvin
        return 836 * pow(ratio, 9.80665 / (287.05 * AirColumn.lapseRate))
    }
}
