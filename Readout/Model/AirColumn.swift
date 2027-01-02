import Foundation

/// Air temperature worked out from a climb, with no thermometer (R-88).
///
/// No iPhone lets an app read a thermometer, but air gives its temperature away: warm air is
/// thinner than cold, so pressure falls more slowly with height in it. The hypsometric equation
/// says exactly how much more slowly, so a barometer and a height are enough — the temperature
/// is in the slope between them:
///
///     height = constant − (R · T / g) · ln(pressure)
///
/// The catch is that it needs a slope. GPS height is out by several metres, which over a 50 m
/// hill is an error of tens of degrees and over a 1,000 m railway is about two. So this also
/// works out how wrong it may be, and has no answer at all until that is worth showing (P-2).
/// The sizes of the error terms were set against simulated climbs, where the answer landed
/// within one `uncertainty` about three times in four and within two nearly always.
///
/// Pure arithmetic, so it is covered by tests with an atmosphere made for the purpose (AGENTS §5).
struct AirColumn: Sendable {
    /// Pressure and height at one moment.
    struct Level: Sendable, Equatable {
        /// Seconds on any clock that runs forwards.
        let time: Double
        /// Hectopascal.
        let pressure: Double
        /// Metres above sea level, from the satellites. Not a height made out of the pressure
        /// itself, which would only give back the temperature that conversion assumed.
        let altitude: Double
        /// The phone's own estimate of how far out `altitude` is, in metres.
        let accuracy: Double

        var isValid: Bool {
            time.isFinite && altitude.isFinite && pressure.isFinite && pressure > 100
                && accuracy.isFinite && accuracy > 0
        }
    }

    /// The air's temperature at one height, and how it changes from there.
    struct Estimate: Sendable, Equatable {
        /// Degrees Celsius, at `altitude`.
        let temperature: Double
        /// Metres: the middle of the climb it was worked out from.
        let altitude: Double
        /// Degrees either way, at `altitude`.
        let uncertainty: Double

        /// The temperature at another height, carried there at the standard 6.5 °C a kilometre.
        func temperature(at height: Double) -> Double {
            temperature - AirColumn.lapseRate * (height - altitude)
        }

        /// The real lapse rate varies by a few degrees a kilometre, so the further from the
        /// middle of the climb, the less sure.
        func uncertainty(at height: Double) -> Double {
            let carried = 0.0025 * abs(height - altitude)
            return (uncertainty * uncertainty + carried * carried).squareRoot()
        }
    }

    /// An answer less certain than this is not given.
    static let worstUncertainty: Double = 5
    /// Older levels are dropped: over hours the weather moves the barometer too.
    static let window: TimeInterval = 3 * 3_600
    /// One level every few seconds is plenty; the errors in a GPS height last minutes.
    static let spacing: TimeInterval = 5

    /// Kelvin per metre, in the standard atmosphere.
    static let lapseRate = 0.0065
    private static let gravity = 9.80665
    private static let gasConstant = 287.05
    private static let freezing = 273.15
    /// Water vapour makes air lighter, which reads as warmth. Middling humidity is assumed.
    private static let assumedHumidity = 0.6

    private(set) var levels: [Level] = []

    /// Metres between the lowest and highest levels held.
    var climb: Double {
        let heights = levels.map(\.altitude)
        guard let lowest = heights.min(), let highest = heights.max() else { return 0 }
        return highest - lowest
    }

    mutating func add(_ level: Level) {
        guard level.isValid else { return }
        forget(before: level.time)
        if let last = levels.last {
            guard level.time - last.time >= Self.spacing else { return }
        }
        levels.append(level)
    }

    /// Lets go of what is too old to speak for `time`. Asked before every answer and not only
    /// when something is added: reopened the next morning, the reading gave yesterday's
    /// mountain until the first new level came in.
    mutating func forget(before time: Double) {
        guard let first = levels.first, let last = levels.last else { return }
        // Well ahead of now means the phone's clock has been put back.
        if last.time - time > 60 {
            levels = []
        } else if time - first.time > Self.window {
            levels.removeAll { $0.time < time - Self.window }
        }
    }

    mutating func removeAll() {
        levels = []
    }

    var estimate: Estimate? { Self.estimate(from: levels) }

    /// Fits the line above to `levels`. Nothing comes back until the climb is tall enough for
    /// the answer to mean something, or when the answer is not one the Earth's air can have —
    /// which is what a pressurised cabin gives.
    static func estimate(from levels: [Level]) -> Estimate? {
        guard levels.count >= 12, let first = levels.first, let last = levels.last else { return nil }
        var kept = levels.map { (x: log($0.pressure), level: $0) }
        var centreX = 0.0, centreZ = 0.0, slope = 0.0, scatter = 0.0

        // Twice, leaving out on the second pass the heights that are nowhere near the line:
        // the first fix out of a tunnel can be a hundred metres adrift.
        for pass in 0..<2 {
            let count = Double(kept.count)
            centreX = kept.reduce(0) { $0 + $1.x } / count
            centreZ = kept.reduce(0) { $0 + $1.level.altitude } / count
            var squares = 0.0, products = 0.0
            for point in kept {
                squares += (point.x - centreX) * (point.x - centreX)
                products += (point.x - centreX) * (point.level.altitude - centreZ)
            }
            guard squares > 0 else { return nil }
            slope = products / squares
            let residual = { (point: (x: Double, level: Level)) in
                point.level.altitude - (centreZ + slope * (point.x - centreX))
            }
            scatter = max((kept.reduce(0) { $0 + residual($1) * residual($1) } / count).squareRoot(), 1)
            if pass == 0 {
                let limit = 3 * scatter
                kept = kept.filter { abs(residual($0)) < limit }
                guard kept.count >= 12 else { return nil }
            }
        }

        let virtual = -slope * gravity / gasConstant
        guard virtual > 200, virtual < 340 else { return nil }
        let temperature = dried(virtual, pressure: exp(centreX))

        // How tall the climb is in effect: a journey that spent most of its time on the level
        // says less than its highest and lowest points suggest.
        let variance = kept.reduce(0) { $0 + ($1.level.altitude - centreZ) * ($1.level.altitude - centreZ) }
        let spread = (variance / Double(kept.count)).squareRoot()
        guard spread > 0 else { return nil }
        let span = spread * 12.0.squareRoot()
        let duration = last.time - first.time
        let accuracies = kept.map(\.level.accuracy).sorted()
        let heightError = max(accuracies[accuracies.count / 2], scatter)
        // GPS height wanders over minutes, so samples closer together than that are not
        // separate evidence; and a slow drift in it, or in the weather, looks like a climb.
        let wander = heightError / (spread * max(duration / 240, 1.5).squareRoot())
        let drift = 0.5 * heightError / span
        let weather = 0.5 * (duration / 3_600) * 8.5 / span
        let relative = wander * wander + drift * drift + weather * weather
        // The last term is the humidity nobody measured.
        let uncertainty = (temperature * temperature * relative + 0.7 * 0.7).squareRoot()
        guard uncertainty <= worstUncertainty else { return nil }

        let celsius = temperature - freezing
        guard celsius > -70, celsius < 60 else { return nil }
        return Estimate(temperature: celsius, altitude: centreZ, uncertainty: uncertainty)
    }

    /// Takes the lightness of water vapour back out of a virtual temperature, in kelvin.
    private static func dried(_ virtual: Double, pressure: Double) -> Double {
        var temperature = virtual
        for _ in 0..<3 {
            let saturation = 6.11 * exp(17.6 * (temperature - freezing) / (temperature - 29.65))
            temperature = virtual / (1 + 0.378 * assumedHumidity * saturation / pressure)
        }
        return temperature
    }
}
