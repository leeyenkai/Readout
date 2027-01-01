import Foundation

/// When a Core Motion sample was measured, as opposed to when the app got round to it.
///
/// Core Motion stamps its samples in seconds since the phone started. Stamped on arrival
/// instead, the samples that queue up behind a slow frame all land at nearly the same moment:
/// a 50 Hz recording keeps one of them, drops the rest, and dates that one late (R-39).
enum SensorClock {
    /// Nothing waits this long. A stamp older than it, or from the future, is not on the clock
    /// this expects, and arrival time is the better answer.
    private static let longestWait: TimeInterval = 30

    /// - Parameters:
    ///   - timestamp: the sample's own, in seconds since the phone started.
    ///   - uptime: the same clock now.
    ///   - now: the wall clock now. Both are read afresh for every sample, so a change to the
    ///     phone's time is followed rather than carried along as an error.
    static func date(
        timestamp: TimeInterval,
        uptime: TimeInterval = ProcessInfo.processInfo.systemUptime,
        now: Date = .now
    ) -> Date {
        let age = uptime - timestamp
        guard age >= 0, age < longestWait else { return now }
        return now.addingTimeInterval(-age)
    }
}
