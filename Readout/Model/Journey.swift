import Foundation

/// One place on a journey, with what every other reading said there (R-90).
struct JourneyPoint: Sendable, Equatable, Identifiable {
    let fix: RecordedCoordinate
    /// Metres travelled from the start to here.
    let distance: Double
    /// Whether positions stopped arriving on the way here, as they do in a tunnel. The line
    /// across is a guess, and is drawn as one.
    let followsGap: Bool
    /// The single figure each reading's tile would show, in stored units. A reading with
    /// nothing to say here is missing rather than zero.
    let values: [ReadingID: Double]

    var id: Int { fix.index }
    var elapsed: Double { fix.elapsed }
}

/// Where a recording went, and what its sensors said along the way: what the map, its colours
/// and the charts under it are all drawn from, so they cannot disagree (R-90).
struct Journey: Sendable, Equatable {
    private(set) var points: [JourneyPoint]
    /// How far out the worked-out temperatures typically are, in °C, when there are any.
    let temperatureUncertainty: Double?
    /// What it came to, from every row recorded. Nothing while the journey is still going, or
    /// for one put together by hand, where the points are all there is.
    private let totals: Summary?
    /// Each reading's lowest and highest, kept as the points arrive. Every button, colour and
    /// chart asks for them on every redraw, and a finger on a chart redraws often.
    private var extents: [ReadingID: Extent] = [:]

    private struct Extent: Equatable {
        var lowest: Double
        var highest: Double
        var count: Int
    }

    static let empty = Journey(points: [])

    init(points: [JourneyPoint], temperatureUncertainty: Double? = nil, totals: Summary? = nil) {
        self.points = points
        self.temperatureUncertainty = temperatureUncertainty
        self.totals = totals
        for point in points { widen(by: point) }
    }

    mutating func append(_ point: JourneyPoint) {
        points.append(point)
        widen(by: point)
    }

    mutating func removeLast() {
        points.removeLast()
    }

    private mutating func widen(by point: JourneyPoint) {
        for (reading, value) in point.values {
            if let extent = extents[reading] {
                extents[reading] = Extent(
                    lowest: min(extent.lowest, value), highest: max(extent.highest, value), count: extent.count + 1
                )
            } else {
                extents[reading] = Extent(lowest: value, highest: value, count: 1)
            }
        }
    }

    var isEmpty: Bool { points.isEmpty }
    var distance: Double { points.last?.distance ?? 0 }
    var route: [RecordedCoordinate] { points.map(\.fix) }

    /// The readings a route can be coloured by, in the order they are offered: height first,
    /// because it is what shapes most of the others. Readings with a direction are left out —
    /// halfway between north and north by way of south is no colour at all.
    static let metrics: [ReadingID] = [
        .gpsAltitude, .airTemperature, .airPressure, .speed, .verticalSpeed, .oxygen, .vibration,
        .relativeAltitude, .soundLevel, .light, .acceleration, .rotationRate, .magneticField,
        .cadence, .locationAccuracy, .battery, .sun,
    ]

    /// What the New Recording sheet ticks for a journey. No microphone and no camera, so it
    /// carries on with the phone locked (R-82, R-83).
    static let suggestedReadings: [ReadingID] = [
        .coordinates, .gpsAltitude, .speed, .locationAccuracy, .airPressure, .relativeAltitude,
        .airTemperature, .verticalSpeed, .oxygen, .vibration,
    ]

    /// The ones this journey has enough of to draw.
    var availableMetrics: [ReadingID] {
        Self.metrics.filter { (extents[$0]?.count ?? 0) > 1 }
    }

    /// The lowest and highest values along the way.
    func range(of metric: ReadingID) -> ClosedRange<Double>? {
        extents[metric].map { $0.lowest...$0.highest }
    }

    /// The point nearest a moment in the recording, for the marker that follows a finger along
    /// a chart.
    func point(atElapsed elapsed: Double) -> JourneyPoint? {
        nearest(to: elapsed, by: \.elapsed)
    }

    /// The point a share of the way through, in time, for stepping along without a finger.
    func point(steppedFrom point: JourneyPoint?, by share: Double) -> JourneyPoint? {
        guard let first = points.first, let last = points.last else { return nil }
        let from = point?.elapsed ?? (share > 0 ? first.elapsed : last.elapsed)
        return self.point(atElapsed: from + share * (last.elapsed - first.elapsed))
    }

    func point(atDistance distance: Double) -> JourneyPoint? {
        nearest(to: distance, by: \.distance)
    }

    /// The point nearest a place, for a tap on the map.
    func point(nearLatitude latitude: Double, longitude: Double) -> JourneyPoint? {
        let target = RecordedCoordinate(index: 0, elapsed: 0, latitude: latitude, longitude: longitude)
        guard target.isValid else { return nil }
        return points.min {
            RoutePlot.separation($0.fix, target) < RoutePlot.separation($1.fix, target)
        }
    }

    /// Both only ever rise along a journey, so this can halve its way there.
    private func nearest(to value: Double, by key: KeyPath<JourneyPoint, Double>) -> JourneyPoint? {
        guard !points.isEmpty, value.isFinite else { return nil }
        var low = 0, high = points.count - 1
        while low < high {
            let middle = (low + high) / 2
            if points[middle][keyPath: key] < value { low = middle + 1 } else { high = middle }
        }
        guard low > 0 else { return points[0] }
        let before = points[low - 1], after = points[low]
        return value - before[keyPath: key] <= after[keyPath: key] - value ? before : after
    }
}

// MARK: - Drawing

extension Journey {
    /// A stretch of the route drawn in one colour.
    struct Stretch: Equatable, Identifiable {
        /// Its first and last points, both included: neighbours share one, so the line has no
        /// breaks in it.
        let range: ClosedRange<Int>
        /// Where its value sits between the journey's lowest and highest, 0 to 1. Nothing where
        /// the reading had nothing to say.
        let level: Double?
        let isGap: Bool

        var id: Int { range.lowerBound }
    }

    /// How many shades a route is drawn in. More could not be told apart on a thin line.
    static let shades = 9

    /// How many points a stretch of a growing journey holds.
    static let growingStep = 16

    /// The unbroken parts of the route, either side of its gaps.
    var runs: [ClosedRange<Int>] {
        var runs: [ClosedRange<Int>] = []
        var start = 0
        for index in points.indices.dropFirst() where points[index].followsGap {
            if index - 1 > start { runs.append(start...(index - 1)) }
            start = index
        }
        if points.count - 1 > start { runs.append(start...(points.count - 1)) }
        return runs
    }

    /// The values the palest and strongest shades stand for. A journey still being recorded
    /// has room left around them: to the exact lowest and highest, every metre climbed changed
    /// the shade of everything behind it.
    func shadeRange(of metric: ReadingID, isGrowing: Bool) -> ClosedRange<Double>? {
        guard let range = range(of: metric) else { return nil }
        guard isGrowing else { return range }
        let roomy = ChartScale.niceDomain(lowest: range.lowerBound, highest: range.upperBound)
        // The room stops at nothing for what cannot be less: no train does −36 km/h.
        return range.lowerBound >= 0 ? max(0, roomy.lowerBound)...roomy.upperBound : roomy
    }

    /// Cuts the route into stretches of one shade each. At most about `limit` of them however
    /// restless the reading is, because each one is a separate shape for the map to draw.
    ///
    /// While the journey is growing they are all the same length instead, so that only the last
    /// one changes as positions arrive. The map fades in any shape that is new to it, and with
    /// all of them new every second the line behind the train blinked.
    func stretches(colouredBy metric: ReadingID?, isGrowing: Bool = false, limit: Int = 240) -> [Stretch] {
        guard points.count > 1 else { return [] }
        let range = metric.flatMap { shadeRange(of: $0, isGrowing: isGrowing) }
        let step = isGrowing ? Self.growingStep : max(1, (points.count - 1) / max(1, limit))
        var stretches: [Stretch] = []

        func append(_ range: ClosedRange<Int>, _ level: Double?, isGap: Bool) {
            if !isGrowing, let last = stretches.last, last.level == level, last.isGap == isGap, !isGap {
                stretches[stretches.count - 1] = Stretch(
                    range: last.range.lowerBound...range.upperBound, level: level, isGap: false
                )
            } else {
                stretches.append(Stretch(range: range, level: level, isGap: isGap))
            }
        }

        var start = 0
        while start < points.count - 1 {
            if points[start + 1].followsGap {
                append(start...(start + 1), nil, isGap: true)
                start += 1
                continue
            }
            var end = start + 1
            while end < points.count - 1, end - start < step, !points[end + 1].followsGap { end += 1 }
            append(start...end, level(of: metric, over: start...end, in: range), isGap: false)
            start = end
        }
        return stretches
    }

    private func level(of metric: ReadingID?, over indices: ClosedRange<Int>, in range: ClosedRange<Double>?) -> Double? {
        guard let metric, let range else { return nil }
        let values = points[indices].compactMap { $0.values[metric] }
        guard !values.isEmpty else { return nil }
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0.5 }
        let fraction = (values.reduce(0, +) / Double(values.count) - range.lowerBound) / span
        let steps = Double(Self.shades - 1)
        return (fraction * steps).rounded() / steps
    }
}

// MARK: - What it came to

extension Journey {
    /// The figures somebody would tell a friend about the trip.
    struct Summary: Equatable, Sendable {
        var distance: Double
        /// Metres up and down in total, which is not the same as highest less lowest.
        var climbed: Double?
        var descended: Double?
        var highest: Double?
        var topSpeed: Double?
    }

    var summary: Summary {
        totals ?? Self.summary(distance: distance) { reading in points.compactMap { $0.values[reading] } }
    }

    /// Works the totals out from whatever each reading recorded, in order.
    static func summary(distance: Double, from values: (ReadingID) -> [Double]) -> Summary {
        // The barometer where there is one: it is steady to under a metre, where GPS wanders
        // by several even standing still and would add a mountain to a walk round the block.
        var barometer = values(.relativeAltitude)
        if barometer.count < 2 { barometer = values(.airPressure).filter { $0 > 0 }.map(height) }
        let satellites = values(.gpsAltitude)
        let changes = barometer.count > 1
            ? climbs(barometer, ignoring: 3)
            : (satellites.count > 1 ? climbs(satellites, ignoring: 10) : nil)
        return Summary(
            distance: distance,
            climbed: changes?.up,
            descended: changes?.down,
            highest: satellites.max(),
            topSpeed: values(.speed).max()
        )
    }

    /// Metres in the standard atmosphere, from hPa. Good for how far something climbed, to a
    /// few per cent, and not for how high it is.
    private static func height(_ pressure: Double) -> Double {
        44_330 * (1 - pow(pressure / 1_013.25, 0.190_3))
    }

    /// Total metres up and down, counting a change of direction only once it has gone further
    /// than the noise does.
    static func climbs(_ heights: [Double], ignoring noise: Double) -> (up: Double, down: Double) {
        guard var anchor = heights.first else { return (0, 0) }
        var extreme = anchor, direction = 0.0, up = 0.0, down = 0.0
        func settle() {
            if extreme > anchor { up += extreme - anchor } else { down += anchor - extreme }
        }
        for height in heights.dropFirst() {
            if direction == 0 {
                guard abs(height - anchor) >= noise else { continue }
                direction = height > anchor ? 1 : -1
                extreme = height
            } else if (height - extreme) * direction > 0 {
                extreme = height
            } else if abs(height - extreme) >= noise {
                settle()
                anchor = extreme
                extreme = height
                direction = -direction
            }
        }
        if direction != 0 { settle() }
        return (up, down)
    }
}
