import MapKit
import SwiftUI

/// The same journey over Apple Maps, for anyone who has asked for it (R-76, R-81, R-90).
struct JourneyMap: View {
    let journey: Journey
    let metric: ReadingID?
    let selected: JourneyPoint?
    var isLive = false
    var style = Style.standard
    /// Room kept clear at the bottom for a card lying over the map.
    var bottomInset: CGFloat = 0
    var isExplorable = false
    let onSelect: (JourneyPoint) -> Void

    enum Style: String, CaseIterable, Identifiable {
        case standard, satellite

        var id: String { rawValue }
        var title: String { self == .standard ? "Map" : "Satellite" }
        var symbol: String { self == .standard ? "map" : "globe.europe.africa" }
    }

    @Environment(\.colorScheme) private var scheme
    @Environment(\.themeAccent) private var accent

    @State private var position = MapCameraPosition.automatic

    private var palette: JourneyPalette {
        // Satellite pictures are dark whatever the phone is set to.
        JourneyPalette(scheme: style == .satellite ? .dark : scheme)
    }

    var body: some View {
        MapReader { proxy in
            Map(position: $position, interactionModes: isExplorable ? .all : []) {
                if journey.points.count > 1 {
                    MapPolyline(coordinates: journey.points.map(\.coordinate))
                        .stroke(palette.casing, style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
                    if isLive {
                        // The map fades in every stretch whose shade has changed, and the line
                        // went dark behind the train while it did. This shows through instead,
                        // except in a tunnel, which is not to look recorded.
                        ForEach(journey.runs, id: \.lowerBound) { run in
                            MapPolyline(coordinates: journey.points[run].map(\.coordinate))
                                .stroke(
                                    metric == nil ? accent : palette.colour(0.5),
                                    style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round)
                                )
                        }
                    }
                    ForEach(journey.stretches(colouredBy: metric, isGrowing: isLive)) { stretch in
                        MapPolyline(coordinates: journey.points[stretch.range].map(\.coordinate))
                            .stroke(colour(of: stretch), style: StrokeStyle(
                                lineWidth: stretch.isGap ? 2.5 : 5,
                                lineCap: stretch.isGap ? .butt : .round,
                                lineJoin: .round,
                                dash: stretch.isGap ? [5, 5] : []
                            ))
                    }
                }
                if let start = journey.points.first {
                    // Dots, as on the plot, and not the map's own flags: beside one of those
                    // the map hides the marker that follows the finger.
                    Annotation("Start", coordinate: start.coordinate) { Dot(colour: .green, size: 14) }
                }
                if let end = journey.points.last, journey.points.count > 1 {
                    if isLive {
                        Annotation("Now", coordinate: end.coordinate) { Dot(colour: accent) }
                    } else {
                        Annotation("End", coordinate: end.coordinate) { Dot(colour: .red, size: 14) }
                    }
                }
                if let selected {
                    Annotation("", coordinate: selected.coordinate) { Dot(colour: accent) }
                }
            }
            // Flat, unlike the map: one that starts out as satellite with its hills standing up
            // leaves out the start, the end and the marker until something else changes.
            .mapStyle(style == .satellite
                ? .hybrid(elevation: .flat)
                : .standard(elevation: .realistic))
            .safeAreaPadding(.bottom, bottomInset)
            // Framed again once the card's height is known, or the route starts out behind it.
            .onChange(of: bottomInset) { _, _ in
                if !position.positionedByUser { position = .automatic }
            }
            .onTapGesture { location in
                guard let place = proxy.convert(location, from: .local),
                      let point = journey.point(nearLatitude: place.latitude, longitude: place.longitude)
                else { return }
                onSelect(point)
            }
            .overlay(alignment: .topTrailing) {
                if isExplorable, position.positionedByUser {
                    Button {
                        withReadoutAnimation(.readoutSmooth) { position = .automatic }
                    } label: {
                        Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                            .font(.footnote.weight(.semibold))
                            .frame(width: 30, height: 30)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .padding(12)
                    .accessibilityLabel("Show the whole route")
                    .transition(.blurReplace)
                }
            }
        }
    }

    private func colour(of stretch: Journey.Stretch) -> Color {
        if stretch.isGap { return palette.missing }
        guard metric != nil else { return accent }
        return stretch.level.map(palette.colour) ?? palette.missing
    }

    private struct Dot: View {
        let colour: Color
        var size: CGFloat = 18

        var body: some View {
            Circle()
                .fill(colour)
                .stroke(.white, lineWidth: 3)
                .frame(width: size, height: size)
                .shadow(radius: 2)
        }
    }
}

private extension JourneyPoint {
    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: fix.latitude, longitude: fix.longitude)
    }
}
