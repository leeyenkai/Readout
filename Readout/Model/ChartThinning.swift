import Foundation

/// Cuts a long trace down to what a chart can show (R-25).
///
/// Five minutes at 10 Hz is 3,000 samples an axis, and a three-axis chart rebuilt all 9,000
/// marks ten times a second, on a plot about 350 points wide. Each slice of time keeps its
/// lowest and highest value, so a spike survives where an average would flatten it.
enum ChartThinning {
    struct Point: Equatable, Sendable {
        let time: Date
        let value: Double
    }

    /// - Parameter slice: how much time each pair of points stands for. Slices start at fixed
    ///   moments rather than at the first sample, so as the window slides along the points
    ///   already drawn stay as they were instead of shimmering.
    static func envelope(_ points: [Point], slice: TimeInterval) -> [Point] {
        guard slice > 0, points.count > 2 else { return points }
        var kept: [Point] = []
        var current: Double?
        var lowest: Point?
        var highest: Point?

        func close() {
            guard let lowest, let highest else { return }
            guard lowest != highest else {
                kept.append(lowest)
                return
            }
            kept.append(contentsOf: lowest.time < highest.time ? [lowest, highest] : [highest, lowest])
        }

        for point in points {
            let index = (point.time.timeIntervalSinceReferenceDate / slice).rounded(.down)
            if index != current {
                close()
                (current, lowest, highest) = (index, point, point)
                continue
            }
            if let low = lowest, point.value < low.value { lowest = point }
            if let high = highest, point.value > high.value { highest = point }
        }
        close()
        return kept
    }
}
