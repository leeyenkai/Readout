import SwiftUI

/// The journey filling the screen: the map with its chart in reach of a thumb (R-90).
struct JourneyScreen: View {
    let journey: Journey
    let isLive: Bool
    let focus: JourneyFocus

    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @State private var style = JourneyMap.Style.standard
    @State private var isConfirmingMaps = false
    @State private var cardHeight: CGFloat = 0

    private var metric: ReadingID? { focus.metric(in: journey) }
    private var isOnSatellite: Bool { settings.usesAppleMaps && style == .satellite }
    /// An accent is lost on the pictures, and on the greens of Apple's own dark map.
    private var barTint: Color {
        isOnSatellite || (settings.usesAppleMaps && scheme == .dark) ? .white : settings.theme.accent
    }

    var body: some View {
        NavigationStack {
            JourneySurface(
                journey: journey, metric: metric, selected: focus.point, isLive: isLive,
                style: style, bottomInset: cardHeight + 12, isExplorable: true, onSelect: { focus.point = $0 }
            )
            .overlay(alignment: .bottom) {
                card
                    .padding(.horizontal, 12)
                    .padding(.bottom, 4)
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { cardHeight = $0 }
            }
            .navigationTitle(isLive ? "Journey so far" : "Journey")
            .navigationBarTitleDisplayMode(.inline)
            .themedSurface()
            // The pictures are dark in every theme, and a light one's black title was lost on
            // them.
            .toolbarColorScheme(isOnSatellite ? .dark : nil, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .tint(barTint)
                }
                ToolbarItem(placement: .topBarLeading) {
                    Menu("Map", systemImage: settings.usesAppleMaps ? style.symbol : "scribble") {
                        Button("Plot, no network", systemImage: "scribble") {
                            withReadoutAnimation { settings.usesAppleMaps = false }
                        }
                        ForEach(JourneyMap.Style.allCases) { option in
                            Button("Apple Maps: \(option.title)", systemImage: option.symbol) {
                                style = option
                                if !settings.usesAppleMaps { isConfirmingMaps = true }
                            }
                        }
                    }
                    .tint(barTint)
                }
            }
            .appleMapsConsent(isPresented: $isConfirmingMaps)
        }
    }

    @ViewBuilder
    private var card: some View {
        if journey.points.count > 1 {
            VStack(alignment: .leading, spacing: 10) {
                headline(metric, at: focus.point ?? (isLive ? journey.points.last : nil))
                if let metric {
                    JourneyKey(
                        journey: journey, metric: metric, isLive: isLive,
                        isOnSatellite: isOnSatellite, units: settings.displayUnits
                    )
                    JourneyChart(
                        journey: journey, metric: metric, axis: focus.axis, units: settings.displayUnits,
                        selected: focus.point, onSelect: { focus.point = $0 }
                    )
                    .frame(height: 110)
                    JourneyMetricPicker(journey: journey, focus: focus)
                }
                if isLive, focus.point != nil { BackToNowButton(focus: focus) }
            }
            .readableLevels()
            .padding(14)
            // Not glass: a thin blue line over whatever the map happens to be showing cannot
            // be read.
            .background(.thickMaterial, in: .rect(cornerRadius: Metrics.cardRadius))
            .clipShape(.rect(cornerRadius: Metrics.cardRadius))
        }
    }

    private func headline(_ metric: ReadingID?, at point: JourneyPoint?) -> some View {
        let descriptor = metric.map(ReadingCatalog.descriptor)
        let units = settings.displayUnits
        return HStack(alignment: .firstTextBaseline) {
            if let point {
                if let descriptor {
                    let value = point.values[descriptor.id].map {
                        ValueFormatting.format($0, unit: descriptor.summaryUnit, units: units).spoken
                    }
                    Text((value != nil && descriptor.estimateNote != nil ? "≈" : "") + (value ?? "—"))
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                    Spacer(minLength: 8)
                }
                Text("\(RecordingNaming.elapsedText(point.elapsed)) · \(ValueFormatting.length(ofJourney: point.distance, units: units).spoken)")
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            } else {
                if let descriptor {
                    Text(descriptor.name)
                        .font(.title3.weight(.semibold))
                    Spacer(minLength: 8)
                }
                Text(descriptor == nil ? "Tap the route to see when you were there" : "Drag along the chart")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
