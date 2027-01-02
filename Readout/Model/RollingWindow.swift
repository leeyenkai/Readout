import Foundation

/// The last few seconds of one figure, for the readings worked out from how it has been moving
/// rather than from what it is: vertical speed from the barometer, vibration from the
/// accelerometer (R-89).
struct RollingWindow: Sendable {
    let length: TimeInterval
    private var samples: [(time: Date, value: Double)] = []

    init(length: TimeInterval) {
        self.length = length
    }

    mutating func add(_ value: Double, at time: Date) {
        guard value.isFinite else { return }
        // A clock that has gone backwards makes nonsense of everything already held.
        if let last = samples.last, time < last.time { samples = [] }
        samples.append((time, value))
        let oldest = time.addingTimeInterval(-length)
        samples.removeAll { $0.time < oldest }
    }

    mutating func removeAll() {
        samples = []
    }

    /// How fast the figure is changing per second, as the slope of a line through the window.
    /// Nothing until the window is half full: two samples a moment apart are mostly noise.
    var rate: Double? {
        guard let first = samples.first, let last = samples.last, samples.count >= 3,
              last.time.timeIntervalSince(first.time) >= length / 2
        else { return nil }
        let times = samples.map { $0.time.timeIntervalSince(first.time) }
        let count = Double(samples.count)
        let meanTime = times.reduce(0, +) / count
        let meanValue = samples.reduce(0) { $0 + $1.value } / count
        var squares = 0.0, products = 0.0
        for (time, sample) in zip(times, samples) {
            squares += (time - meanTime) * (time - meanTime)
            products += (time - meanTime) * (sample.value - meanValue)
        }
        return squares > 0 ? products / squares : nil
    }

    /// The root mean square: how strong something that swings both ways is.
    var strength: Double? {
        guard samples.count >= 3 else { return nil }
        return (samples.reduce(0) { $0 + $1.value * $1.value } / Double(samples.count)).squareRoot()
    }
}
