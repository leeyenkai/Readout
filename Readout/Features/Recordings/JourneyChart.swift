import Accessibility
import Charts
import SwiftUI

/// One reading along a journey, by time or by distance. Dragging along it moves the marker on
/// the map (R-90).
struct JourneyChart: View {
    let journey: Journey
    let metric: ReadingID
    let axis: Axis
    let units: DisplayUnits
    let selected: JourneyPoint?
    let onSelect: (JourneyPoint) -> Void

    enum Axis: String, CaseIterable, Identifiable {
        case time, distance

        var id: String { rawValue }
        var title: String { self == .time ? "Time" : "Distance" }
    }

    @Environment(\.themeAccent) private var accent

    private struct Mark: Identifiable {
        let id: Int
        let x: Double
        let y: Double
        /// Which unbroken run it belongs to, so the line stops where the reading did.
        let run: Int
    }

    private var descriptor: ReadingDescriptor { ReadingCatalog.descriptor(metric) }
    private var presentation: UnitPresentation { descriptor.summaryUnit.presentation(units) }

    var body: some View {
        let marks = marks
        let domain = domain(marks)
        let digits = ChartScale.digits(presentation.digits, over: domain.upperBound - domain.lowerBound)
        Chart {
            ForEach(marks) { mark in
                LineMark(
                    x: .value(axis.title, mark.x),
                    y: .value(descriptor.name, mark.y),
                    series: .value("Run", mark.run)
                )
                .foregroundStyle(accent)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            if let selected {
                RuleMark(x: .value(axis.title, position(of: selected)))
                    .foregroundStyle(Color.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    // The marker repeats a value the line already has.
                    .accessibilityHidden(true)
                if let value = selected.values[metric] {
                    PointMark(
                        x: .value(axis.title, position(of: selected)),
                        y: .value(descriptor.name, presentation.convert(value))
                    )
                    .foregroundStyle(accent)
                    .symbolSize(70)
                    .accessibilityHidden(true)
                }
            }
        }
        .chartXScale(domain: 0...max(journey.points.last.map(position) ?? 1, 0.001))
        .chartYScale(domain: domain)
        .scrubbable { position in
            let point = axis == .time
                ? journey.point(atElapsed: position)
                : journey.point(atDistance: position / distanceScale)
            if let point { onSelect(point) }
        }
        .chartXAxis {
            AxisMarks(values: axis == .time
                ? .stride(by: ChartScale.timeStep(for: journey.points.last?.elapsed ?? 0))
                : .automatic(desiredCount: 4)
            ) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let position = value.as(Double.self) {
                        Text(label(position)).font(.caption2).monospacedDigit()
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(ValueFormatting.decimal(number, digits: digits))
                            .font(.caption2)
                            .monospacedDigit()
                    }
                }
            }
        }
        .chartLegend(.hidden)
        .chartTypeSize()
        .accessibilityLabel("\(descriptor.name) along the journey")
    }

    private var marks: [Mark] {
        let step = max(1, journey.points.count / 400)
        var run = 0
        var wasMissing = false
        var marks: [Mark] = []
        for index in stride(from: 0, to: journey.points.count, by: step) {
            let point = journey.points[index]
            // A gap can fall between the points drawn, so the ones passed over are asked too.
            if journey.points[max(0, index - step + 1)...index].contains(where: \.followsGap) { wasMissing = true }
            guard let value = point.values[metric] else {
                wasMissing = true
                continue
            }
            if wasMissing { run += 1 }
            wasMissing = false
            marks.append(Mark(id: point.id, x: position(of: point), y: presentation.convert(value), run: run))
        }
        return marks
    }

    private func domain(_ marks: [Mark]) -> ClosedRange<Double> {
        guard let lowest = marks.map(\.y).min(), let highest = marks.map(\.y).max() else { return 0...1 }
        let band = ChartScale.widened(lowest: lowest, highest: highest, digits: presentation.digits)
        let padding = (band.highest - band.lowest) * 0.12
        return (band.lowest - padding)...(band.highest + padding)
    }

    private var distanceScale: Double { ValueUnit.distance.presentation(units).scale }

    private func position(of point: JourneyPoint) -> Double {
        axis == .time ? point.elapsed : point.distance * distanceScale
    }

    private func label(_ position: Double) -> String {
        guard axis == .distance else { return RecordingNaming.elapsedText(position) }
        let length = journey.distance * distanceScale
        // A stroll of 150 m has its gridlines a few hundredths of a kilometre apart.
        if length < 1 {
            return "\(ValueFormatting.decimal(position, digits: ChartScale.digits(1, over: length))) \(ValueUnit.distance.presentation(units).symbol)"
        }
        let isWhole = abs(position - position.rounded()) < 0.01
        return "\(ValueFormatting.decimal(position, digits: length < 5 || !isWhole ? 1 : 0)) \(ValueUnit.distance.presentation(units).symbol)"
    }
}
