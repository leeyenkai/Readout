import SwiftUI

/// What is being looked at on a journey: which reading, by time or distance, and where. Shared
/// by the card, the full-screen map and the charts below them, so they all point at one place.
///
/// An object rather than a value, so that a finger moving along a chart redraws only what shows
/// the place. As a value in the screen's own state it redrew every chart of the recording.
@Observable
@MainActor
final class JourneyFocus {
    var metric: ReadingID?
    var axis = JourneyChart.Axis.time
    /// Nil is the whole journey, or the latest place on one still being recorded.
    var point: JourneyPoint?

    /// The chosen reading, or the first this journey has.
    func metric(in journey: Journey) -> ReadingID? {
        let available = journey.availableMetrics
        if let metric, available.contains(metric) { return metric }
        return available.first
    }
}

/// A journey on one card: where it went, coloured by a reading, with that reading's chart
/// underneath and every reading's value at the place being looked at (R-76, R-90).
///
/// The plot is what shows by default. Readout makes no network requests, and a street map is
/// somebody else's tiles fetched over one (R-59). Apple Maps is offered beside it, with the
/// trade spelled out, and stays off until somebody says otherwise (R-81).
struct JourneyPanel: View {
    let journey: Journey
    /// How many positions were recorded. The route drawn from them is thinned as it grows.
    let positionCount: Int
    var isLive = false
    var drawsOn = false
    @Bindable var focus: JourneyFocus

    @Environment(AppSettings.self) private var settings
    @State private var isConfirmingMaps = false
    @State private var isExpanded = false

    private var metric: ReadingID? { focus.metric(in: journey) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHeader(title: isLive ? "Journey so far" : "Journey", symbol: "map") {
                Text(ValueFormatting.length(ofJourney: journey.distance, units: settings.displayUnits).spoken)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }

            JourneySurface(
                journey: journey, metric: metric, selected: focus.point,
                isLive: isLive, drawsOn: drawsOn, onSelect: select
            )
            .frame(height: 280)
            .clipShape(.rect(cornerRadius: Metrics.insetRadius))
            .overlay(alignment: .topTrailing) {
                Button { isExpanded = true } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.footnote.weight(.semibold))
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .padding(8)
                .accessibilityLabel("Full screen")
            }

            if let metric {
                JourneyKey(journey: journey, metric: metric, isLive: isLive, units: settings.displayUnits)
                JourneyMetricPicker(journey: journey, focus: focus)
                JourneyChart(
                    journey: journey, metric: metric, axis: focus.axis,
                    units: settings.displayUnits, selected: focus.point, onSelect: select
                )
                .frame(height: 130)
                JourneyAxisPicker(axis: $focus.axis)
            }
            if journey.points.count > 1 {
                JourneyPlace(journey: journey, focus: focus, isLive: isLive, units: settings.displayUnits)
            }
            if metric == .airTemperature { temperatureNote }

            footer
        }
        .motion(.readoutSmooth, value: settings.usesAppleMaps)
        .readoutCard(padding: 14)
        .appleMapsConsent(isPresented: $isConfirmingMaps)
        .fullScreenCover(isPresented: $isExpanded) {
            JourneyScreen(journey: journey, isLive: isLive, focus: focus)
        }
    }

    private func select(_ point: JourneyPoint) {
        focus.point = point
    }

    /// The same honesty the reading itself owes, where its figures are drawn on a map (P-2).
    private var temperatureNote: some View {
        let margin = journey.temperatureUncertainty.map { uncertainty in
            settings.displayUnits.usesFahrenheit
                ? ", give or take \(Int((uncertainty * 1.8).rounded(.up))) °F"
                : ", give or take \(Int(uncertainty.rounded(.up))) °C"
        } ?? ""
        return Text("Outdoor air temperature, worked out from air pressure and GPS height\(margin). Not measured by a thermometer.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text(positionCount == 1 ? "1 position" : "\(positionCount.formatted()) positions")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                Spacer(minLength: 0)
                if settings.usesAppleMaps {
                    Button("Use the plot", systemImage: "scribble") {
                        withReadoutAnimation { settings.usesAppleMaps = false }
                    }
                    .modifier(FooterButton())
                } else {
                    Button("Show on Apple Maps", systemImage: "map") { isConfirmingMaps = true }
                        .modifier(FooterButton())
                }
            }
            .frame(minHeight: 44)

            Text(settings.usesAppleMaps
                ? "Apple Maps downloads its own map tiles. The route itself stays on this iPhone."
                : "Plotted from this recording's own positions — north up, no network needed.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// A text button among captions, with room for a thumb round it.
private struct FooterButton: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.caption.weight(.semibold))
            .foregroundStyle(.tint)
            .frame(minHeight: 44)
            .contentShape(.rect)
    }
}

/// The map or the plot, whichever the user has chosen.
struct JourneySurface: View {
    let journey: Journey
    let metric: ReadingID?
    let selected: JourneyPoint?
    var isLive = false
    var drawsOn = false
    var style = JourneyMap.Style.standard
    var bottomInset: CGFloat = 0
    /// Whether the map can be moved about. Not on the card, where it is in the way of a finger
    /// scrolling the page.
    var isExplorable = false
    let onSelect: (JourneyPoint) -> Void

    @Environment(AppSettings.self) private var settings

    var body: some View {
        Group {
            if settings.usesAppleMaps {
                JourneyMap(
                    journey: journey, metric: metric, selected: selected, isLive: isLive,
                    style: style, bottomInset: bottomInset, isExplorable: isExplorable, onSelect: onSelect
                )
            } else {
                JourneyPlot(
                    journey: journey, metric: metric, selected: selected, isLive: isLive,
                    drawsOn: drawsOn, onSelect: onSelect
                )
                .padding(.bottom, bottomInset)
                // Behind the card lying over it too, or the plot stops short in a straight edge.
                .background(Color.primary.opacity(0.06))
            }
        }
        .transition(.blurReplace)
        .chartTypeSize()
        // Dragging and tapping are no use to somebody who cannot see the route, so VoiceOver
        // moves along it a twentieth at a time (R-52).
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Route, \(ValueFormatting.length(ofJourney: journey.distance, units: settings.displayUnits).spoken) long")
        .accessibilityValue(spokenPlace)
        .accessibilityHint(journey.points.count > 1 ? "Swipe up or down to move along it." : "")
        .accessibilityAdjustableAction { direction in
            if let point = journey.point(steppedFrom: selected, by: direction == .increment ? 0.05 : -0.05) {
                onSelect(point)
            }
        }
    }

    private var spokenPlace: String {
        guard let point = selected ?? (isLive ? journey.points.last : nil) else { return "" }
        let units = settings.displayUnits
        let place = "\(RecordingNaming.elapsedText(point.elapsed)), \(ValueFormatting.length(ofJourney: point.distance, units: units).spoken) along"
        guard let metric, let value = point.values[metric] else { return place }
        let descriptor = ReadingCatalog.descriptor(metric)
        return "\(place), \(descriptor.name) \(ValueFormatting.format(value, unit: descriptor.summaryUnit, units: units).spoken)"
    }
}

/// What the route's colours stand for.
struct JourneyKey: View {
    let journey: Journey
    let metric: ReadingID
    var isLive = false
    /// Satellite pictures are dark in every theme, and the route over them is drawn in the
    /// shades that suit: the other way round from a light theme's.
    var isOnSatellite = false
    let units: DisplayUnits

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let range = journey.shadeRange(of: metric, isGrowing: isLive) {
            let lowest = text(range.lowerBound, in: range)
            let highest = text(range.upperBound, in: range)
            HStack(spacing: 8) {
                Text(lowest)
                Capsule()
                    .fill(JourneyPalette(scheme: isOnSatellite ? .dark : scheme).key)
                    // Or its pale end runs out into a light card.
                    .strokeBorder(.faintFill)
                    .frame(height: 6)
                Text(highest)
            }
            .font(.caption2)
            .monospacedDigit()
            .lineLimit(1)
            .foregroundStyle(.secondary)
            .chartTypeSize()
            .accessibilityElement()
            .accessibilityLabel("Route coloured from \(lowest) to \(highest)")
        }
    }

    private func text(_ value: Double, in range: ClosedRange<Double>) -> String {
        let presentation = ReadingCatalog.descriptor(metric).summaryUnit.presentation(units)
        guard presentation.style == .decimal else {
            return ValueFormatting.format(value, unit: ReadingCatalog.descriptor(metric).summaryUnit, units: units).spoken
        }
        let digits = ChartScale.digits(presentation.digits, over: (range.upperBound - range.lowerBound) * presentation.scale)
        return "\(ValueFormatting.decimal(presentation.convert(value), digits: digits)) \(presentation.symbol)"
    }
}

/// The readings a journey can be coloured by.
struct JourneyMetricPicker: View {
    let journey: Journey
    let focus: JourneyFocus

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(journey.availableMetrics) { metric in
                    let descriptor = ReadingCatalog.descriptor(metric)
                    let isChosen = metric == focus.metric(in: journey)
                    Button {
                        withReadoutAnimation { focus.metric = metric }
                    } label: {
                        Label(descriptor.name, systemImage: descriptor.symbol)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(isChosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(
                                isChosen ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(.faintFill),
                                in: .capsule
                            )
                            .frame(minHeight: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isChosen ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
        // Out to the card's own edge and no further: unclipped, the row ran on over the
        // background to the side of the screen.
        .contentMargins(.horizontal, Self.cardPadding, for: .scrollContent)
        .mask {
            HStack(spacing: 0) {
                fade(from: .clear, to: .black)
                Color.black
                fade(from: .black, to: .clear)
            }
        }
        .padding(.horizontal, -Self.cardPadding)
    }

    /// What both cards this sits in are padded by.
    private static let cardPadding: CGFloat = 14

    /// A button cut off by the edge fades into it, which says there are more to scroll to.
    private func fade(from start: Color, to end: Color) -> some View {
        LinearGradient(colors: [start, end], startPoint: .leading, endPoint: .trailing)
            .frame(width: Self.cardPadding)
    }
}

struct JourneyAxisPicker: View {
    @Binding var axis: JourneyChart.Axis

    var body: some View {
        Picker("Along the bottom", selection: $axis) {
            ForEach(JourneyChart.Axis.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
    }
}

/// Everything known about one place on the way: when, how far along, and each reading there.
struct JourneyPlace: View {
    let journey: Journey
    let focus: JourneyFocus
    var isLive = false
    let units: DisplayUnits

    /// Wider with larger text, so there are fewer columns rather than values cut short (R-52).
    @ScaledMetric(relativeTo: .footnote) private var columnWidth: CGFloat = 96

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: columnWidth), spacing: 10, alignment: .topLeading)]
    }

    var body: some View {
        if let point = focus.point ?? (isLive ? journey.points.last : nil) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("\(isLive && focus.point == nil ? "Now" : "At \(RecordingNaming.elapsedText(point.elapsed))") · \(ValueFormatting.length(ofJourney: point.distance, units: units).spoken) along")
                        .font(.footnote.weight(.semibold))
                        .monospacedDigit()
                    Spacer(minLength: 8)
                    if isLive, focus.point != nil { BackToNowButton(focus: focus) }
                }
                LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                    ForEach(journey.availableMetrics) { metric in
                        let descriptor = ReadingCatalog.descriptor(metric)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(descriptor.name)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                            Text(text(descriptor, at: point))
                                .font(.footnote.weight(.semibold))
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        } else {
            Text(journey.availableMetrics.isEmpty
                ? "Tap the route to see when you were there."
                : "Drag along the chart, or tap the route, to see every reading at that place.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func text(_ descriptor: ReadingDescriptor, at point: JourneyPoint) -> String {
        guard let value = point.values[descriptor.id] else { return "—" }
        let formatted = ValueFormatting.format(value, unit: descriptor.summaryUnit, units: units)
        return (descriptor.estimateNote == nil ? "" : "≈") + formatted.spoken
    }
}

/// Goes back to following a journey as it happens, once a place on it has been looked at.
struct BackToNowButton: View {
    let focus: JourneyFocus

    var body: some View {
        Button("Back to now", systemImage: "location.fill") {
            withReadoutAnimation { focus.point = nil }
        }
        .modifier(FooterButton())
    }
}

/// What the journey came to: how far, how high, how fast (R-90).
struct JourneySummaryPanel: View {
    let journey: Journey
    let duration: TimeInterval
    let units: DisplayUnits

    @ScaledMetric(relativeTo: .subheadline) private var columnWidth: CGFloat = 100

    private var columns: [GridItem] { [GridItem(.adaptive(minimum: columnWidth), spacing: 12)] }

    var body: some View {
        let summary = journey.summary
        LazyVGrid(columns: columns, spacing: 14) {
            let distance = ValueFormatting.length(ofJourney: summary.distance, units: units).spoken
            StatColumn(label: "Distance", text: distance, spoken: distance)
            StatColumn(
                label: "Time", text: RecordingNaming.elapsedText(duration),
                spoken: Duration.seconds(duration).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
            )
            figure("Climbed", summary.climbed, .altitude)
            figure("Descended", summary.descended, .altitude)
            figure("Highest", summary.highest, .altitude)
            figure("Top speed", summary.topSpeed, .speed)
        }
        .readoutCard(padding: 14)
    }

    /// Left out altogether when the recording has nothing to work it out from.
    @ViewBuilder
    private func figure(_ label: String, _ value: Double?, _ unit: ValueUnit) -> some View {
        if let value {
            let presentation = unit.presentation(units)
            // A climb to a tenth of a metre claims more than any of this knows.
            let digits = unit == .altitude ? 0 : presentation.digits
            let text = "\(ValueFormatting.decimal(presentation.convert(value), digits: digits)) \(presentation.symbol)"
            StatColumn(label: label, text: text, spoken: text)
        }
    }
}
