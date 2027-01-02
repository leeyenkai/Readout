import Foundation

/// Puts a recording's separate files back together as one journey (R-90).
///
/// Every reading is logged at its own times, so what each said at a given place has to be read
/// off between its samples. Pure, and run off the main actor: a day's recording is a lot of rows.
enum JourneyBuilder {
    /// Positions are marked as a gap after this long without one.
    static let longestStep: TimeInterval = 30
    /// A position known only this badly — in metres — is a guess at the district, and one
    /// at the start of a recording used to draw a spike across the map to it.
    static let worstAccuracy: Double = 200

    /// How many positions are drawn. Every one counts towards the totals.
    static let drawnPositions = 2_000

    /// What is read back whole rather than thinned. They arrive about once a second, so a day
    /// of them is not a lot, and a distance added up from every eighth position cuts corners.
    static let readInFull: Set<ReadingID> = [
        .coordinates, .locationAccuracy, .gpsAltitude, .speed, .relativeAltitude, .airPressure,
    ]
    /// More than a day of one a second.
    static let mostRows = 100_000

    static func rows(of reading: ReadingID) -> Int {
        readInFull.contains(reading) ? mostRows : 3_200
    }

    /// The positions good enough to draw. With too few of them, all of them: a rough route
    /// says more than none, and with Precise Location off every position is a rough one.
    static func fixes(_ coordinates: RecordedSeries, accuracy: RecordedSeries?) -> [RecordedCoordinate] {
        let all = coordinates.coordinates(limit: .max)
        guard let accuracy = accuracy.map({ Track($0, channel: 0) }) else { return all }
        let good = all.filter { (accuracy.value(at: $0.elapsed) ?? 0) <= worstAccuracy }
        return good.count > 1 ? good : all
    }

    static func journey(from series: [ReadingID: RecordedSeries]) -> Journey {
        guard let coordinates = series[.coordinates] else { return .empty }
        let accuracy = series[.locationAccuracy].map { Track($0, channel: 0) }
        let fixes = fixes(coordinates, accuracy: series[.locationAccuracy])
        guard fixes.count > 1 else {
            return Journey(points: fixes.map {
                JourneyPoint(fix: $0, distance: 0, followsGap: false, values: [:])
            })
        }

        var tracks: [ReadingID: Track] = [:]
        for metric in Journey.metrics {
            guard let recorded = series[metric] else { continue }
            tracks[metric] = Track(recorded, summarisedAs: ReadingCatalog.descriptor(metric).tile)
        }
        // With the whole journey to go on, the temperature at the bottom can use what was
        // learnt by the top. The one logged along the way is blank until the first few hundred
        // metres are climbed.
        // Where that has no answer, what was logged still stands.
        let air = airColumn(series)

        let typicalStep = median(zip(fixes, fixes.dropFirst()).map { $1.elapsed - $0.elapsed })
        let longestStep = max(longestStep, typicalStep * 5)
        var points: [JourneyPoint] = []
        let stride = max(1, Int((Double(fixes.count) / Double(drawnPositions)).rounded(.up)))
        points.reserveCapacity(fixes.count / stride + 2)
        var distance = 0.0
        var uncertainties: [Double] = []
        var hasGap = false
        for (index, fix) in fixes.enumerated() {
            if index > 0 {
                distance += RoutePlot.separation(fixes[index - 1], fix)
                hasGap = hasGap || fix.elapsed - fixes[index - 1].elapsed > longestStep
            }
            // The last one is where the journey ended, whichever it falls on.
            guard index % stride == 0 || index == fixes.count - 1 else { continue }
            var values = tracks.compactMapValues { $0.value(at: fix.elapsed) }
            if let air, let height = values[.gpsAltitude], let answer = air.answer(at: fix.elapsed, height: height) {
                values[.airTemperature] = answer.temperature
                uncertainties.append(answer.uncertainty)
            }
            points.append(JourneyPoint(
                fix: fix,
                distance: distance,
                followsGap: hasGap,
                values: values
            ))
            hasGap = false
        }
        // From every row, or a peak between two drawn positions went missing, and the top
        // speed here disagreed with the one on the speed chart below it.
        let totals = Journey.summary(distance: distance) { reading in
            guard let recorded = series[reading], let values = recorded.channels.first else { return [] }
            let isFromFix = reading == .gpsAltitude || reading == .speed
            return zip(recorded.elapsed, values).compactMap { elapsed, value in
                guard value.isFinite else { return nil }
                // A position that is a guess has a height and speed to match.
                if isFromFix, let error = accuracy?.value(at: elapsed), error > worstAccuracy { return nil }
                return value
            }
        }
        return Journey(
            points: points,
            temperatureUncertainty: uncertainties.isEmpty ? nil : median(uncertainties),
            totals: totals
        )
    }

    // MARK: - Temperature

    /// The air over the whole journey, as a fresh estimate every ten minutes: on a long day it
    /// warms and cools. Nothing if the recording lacks what it takes, or never climbed.
    private static func airColumn(_ series: [ReadingID: RecordedSeries]) -> Air? {
        guard let pressure = series[.airPressure], let altitude = series[.gpsAltitude],
              let heights = altitude.channels.first else { return nil }
        let pressures = Track(pressure, channel: 0)
        let errors = series[.locationAccuracy].map { Track($0, channel: 1) }
        var levels: [AirColumn.Level] = []
        for (elapsed, height) in zip(altitude.elapsed, heights) {
            guard elapsed - (levels.last?.time ?? -.infinity) >= AirColumn.spacing,
                  let pressure = pressures.value(at: elapsed) else { continue }
            // Not every recording kept its accuracy. Eight metres is what a phone with a fair
            // view of the sky usually claims.
            let level = AirColumn.Level(
                time: elapsed, pressure: pressure, altitude: height,
                accuracy: errors.map { $0.value(at: elapsed) ?? .nan } ?? 8
            )
            if level.isValid { levels.append(level) }
        }
        guard let first = levels.first?.time, let last = levels.last?.time else { return nil }

        var estimates: [(time: Double, estimate: AirColumn.Estimate)] = []
        let reach = AirColumn.window / 2
        for centre in stride(from: first, through: last, by: 600) {
            let nearby = levels.filter { abs($0.time - centre) <= reach }
            if let estimate = AirColumn.estimate(from: nearby) { estimates.append((centre, estimate)) }
        }
        return estimates.isEmpty ? nil : Air(estimates: estimates)
    }

    private struct Air {
        let estimates: [(time: Double, estimate: AirColumn.Estimate)]

        func answer(at elapsed: Double, height: Double) -> (temperature: Double, uncertainty: Double)? {
            let next = estimates.firstIndex { $0.time >= elapsed } ?? estimates.count
            let before = next > 0 ? estimates[next - 1] : nil
            let after = next < estimates.count ? estimates[next] : nil
            guard let nearest = [before, after].compactMap({ $0 }).min(by: {
                abs($0.time - elapsed) < abs($1.time - elapsed)
            }), abs(nearest.time - elapsed) <= 900 else { return nil }
            let uncertainty = nearest.estimate.uncertainty(at: height)
            guard uncertainty <= AirColumn.worstUncertainty else { return nil }
            guard let before, let after, after.time - before.time <= 601 else {
                return (nearest.estimate.temperature(at: height), uncertainty)
            }
            // Eased from one to the next, so the chart does not step every ten minutes.
            let share = (elapsed - before.time) / (after.time - before.time)
            let blended = before.estimate.temperature(at: height) * (1 - share)
                + after.estimate.temperature(at: height) * share
            return (blended, uncertainty)
        }
    }

    // MARK: - Reading between the samples

    /// One recorded figure that can be asked for at any moment.
    struct Track {
        private let elapsed: [Double]
        private let values: [Double]
        private let longestGap: TimeInterval

        init(_ series: RecordedSeries, channel: Int) {
            self.init(series, summarisedAs: .channel(channel))
        }

        init(_ series: RecordedSeries, summarisedAs summary: TileSummary) {
            var elapsed: [Double] = [], values: [Double] = []
            for (index, moment) in series.elapsed.enumerated() {
                let value: Double = switch summary {
                case .channel(let channel):
                    series.channels.indices.contains(channel) && series.channels[channel].indices.contains(index)
                        ? series.channels[channel][index] : .nan
                case .magnitude:
                    series.channels.prefix(3).reduce(0) { total, channel in
                        channel.indices.contains(index) ? total + channel[index] * channel[index] : .nan
                    }.squareRoot()
                case .state, .coordinates:
                    .nan
                }
                guard value.isFinite, moment > elapsed.last ?? -.infinity else { continue }
                elapsed.append(moment)
                values.append(value)
            }
            self.elapsed = elapsed
            self.values = values
            // A long recording is read back thinned, so what counts as a gap grows with it.
            let typical = JourneyBuilder.median(zip(series.elapsed, series.elapsed.dropFirst()).map { $1 - $0 })
            longestGap = max(JourneyBuilder.longestStep, typical * 5)
        }

        /// A straight line between the samples either side, or nothing where they are too far
        /// apart for one to mean anything.
        func value(at moment: Double) -> Double? {
            guard !elapsed.isEmpty else { return nil }
            var low = 0, high = elapsed.count
            while low < high {
                let middle = (low + high) / 2
                if elapsed[middle] < moment { low = middle + 1 } else { high = middle }
            }
            guard low < elapsed.count else {
                return moment - elapsed[low - 1] <= longestGap ? values[low - 1] : nil
            }
            guard low > 0 else {
                return elapsed[0] - moment <= longestGap ? values[0] : nil
            }
            let width = elapsed[low] - elapsed[low - 1]
            guard width <= longestGap else { return nil }
            let share = (moment - elapsed[low - 1]) / width
            return values[low - 1] + (values[low] - values[low - 1]) * share
        }
    }

    static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        return values.sorted()[values.count / 2]
    }
}

/// A journey while it is happening, built up one position at a time (R-79, R-90).
///
/// Thinned as it grows, the way a finished recording is when it is read back: the screen wants
/// the shape of the journey, and the CSV keeps every position regardless. The distance is added
/// up before any are dropped, so it never goes backwards.
struct JourneyTracker {
    private(set) var journey = Journey.empty
    /// Every position taken, drawn or not.
    private(set) var count = 0

    private var stride = 1
    private var distance = 0.0
    private var last: RecordedCoordinate?
    private var hasGap = false
    /// The newest position is always the last point, kept or not: thinned away, the marker on
    /// a long journey trailed a fast train by a kilometre.
    private var isLastProvisional = false
    private let limit: Int

    init(limit: Int = 2_000) {
        self.limit = limit
    }

    mutating func add(elapsed: Double, latitude: Double, longitude: Double, values: [ReadingID: Double]) {
        let fix = RecordedCoordinate(index: count, elapsed: elapsed, latitude: latitude, longitude: longitude)
        guard fix.isValid else { return }
        defer { count += 1 }
        if let last {
            distance += RoutePlot.separation(last, fix)
            hasGap = hasGap || elapsed - last.elapsed > JourneyBuilder.longestStep
        }
        last = fix
        if isLastProvisional { journey.removeLast() }
        journey.append(JourneyPoint(
            fix: fix, distance: distance, followsGap: hasGap, values: values.filter { $0.value.isFinite }
        ))
        isLastProvisional = count % stride != 0
        guard !isLastProvisional else { return }
        hasGap = false
        if journey.points.count >= limit { halve() }
    }

    private mutating func halve() {
        let points = journey.points
        journey = Journey(points: Swift.stride(from: 0, to: points.count, by: 2).map { index in
            let point = points[index]
            // A gap just before a dropped point is still a gap in the line that is left.
            guard index > 0, points[index - 1].followsGap else { return point }
            return JourneyPoint(fix: point.fix, distance: point.distance, followsGap: true, values: point.values)
        })
        stride *= 2
        // The newest position is kept whichever side of the thinning it fell.
        if let newest = points.last, newest != journey.points.last {
            journey.append(newest)
            isLastProvisional = true
            hasGap = newest.followsGap
        }
    }
}
