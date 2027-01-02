import Foundation

/// Where the sun is in the sky from a place and a time (R-89).
///
/// The short form of the astronomical almanac's formulae, good to about a hundredth of a degree
/// for decades either side of now — far finer than anybody can point a phone.
enum SunPosition {
    struct Direction: Equatable, Sendable {
        /// Degrees above the horizon; negative once it has set.
        let elevation: Double
        /// Degrees clockwise from true north.
        let azimuth: Double
    }

    static func direction(at time: Date, latitude: Double, longitude: Double) -> Direction {
        // Days since noon on 1 January 2000, which the formulae count from.
        let days = time.timeIntervalSince1970 / 86_400 + 2_440_587.5 - 2_451_545
        let meanLongitude = 280.460 + 0.9856474 * days
        let anomaly = radians(357.528 + 0.9856003 * days)
        let ecliptic = radians(meanLongitude + 1.915 * sin(anomaly) + 0.020 * sin(2 * anomaly))
        let tilt = radians(23.439 - 0.0000004 * days)

        let ascension = atan2(cos(tilt) * sin(ecliptic), cos(ecliptic))
        let declination = asin(sin(tilt) * sin(ecliptic))
        let sidereal = radians(280.46061837 + 360.98564736629 * days + longitude)
        let hourAngle = sidereal - ascension
        let φ = radians(latitude)

        let elevation = asin(sin(φ) * sin(declination) + cos(φ) * cos(declination) * cos(hourAngle))
        let azimuth = atan2(
            -sin(hourAngle),
            tan(declination) * cos(φ) - sin(φ) * cos(hourAngle)
        )
        return Direction(
            elevation: elevation.degrees,
            azimuth: AngleWrap.fullTurn.normalised(azimuth.degrees)
        )
    }

    private static func radians(_ degrees: Double) -> Double {
        degrees.truncatingRemainder(dividingBy: 360) * .pi / 180
    }
}
