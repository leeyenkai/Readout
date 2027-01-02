import SwiftUI

/// The shape of a journey, small enough for the list of recordings (R-42, R-90).
struct RouteThumbnail: View {
    let session: RecordingSession

    @Environment(RecordingService.self) private var recorder
    @State private var route: [RecordedCoordinate] = []

    /// Kept for as long as the app runs. A recording never changes once saved, and its file
    /// would otherwise be read again every time its row scrolled back into view.
    private static var known: [UUID: [RecordedCoordinate]] = [:]

    var body: some View {
        GeometryReader { geometry in
            if route.count > 1, let layout = RoutePlot.layout(route, in: geometry.size, inset: 7) {
                RouteLine(points: layout.points)
                    .stroke(.tint, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            } else {
                Image(systemName: "map")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.tint)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 40, height: 40)
        .background(.tint.opacity(0.14), in: .rect(cornerRadius: 10))
        .accessibilityHidden(true)
        .task(id: session.identifier) { await load() }
    }

    private func load() async {
        let identifier = session.identifier
        if let known = Self.known[identifier] {
            route = known
            return
        }
        guard let track = session.tracks.first(where: { $0.reading == .coordinates }) else { return }
        let url = recorder.store.fileURL(for: track, in: session)
        let accuracy = session.tracks.first { $0.reading == .locationAccuracy }
            .map { recorder.store.fileURL(for: $0, in: session) }
        let loaded = await Task.detached(priority: .utility) { () -> [RecordedCoordinate] in
            guard let positions = RecordedSeries(contentsOf: url, maximumRows: 240) else { return [] }
            // The same positions the journey itself is drawn from, or its shape here would be
            // a spike to a bad first fix with everything else squashed at the end of it.
            return JourneyBuilder.fixes(
                positions, accuracy: accuracy.flatMap { RecordedSeries(contentsOf: $0, maximumRows: 240) }
            )
        }.value
        Self.known[identifier] = loaded
        route = loaded
    }
}
