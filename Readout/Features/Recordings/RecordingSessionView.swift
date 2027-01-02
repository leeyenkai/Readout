import Accessibility
import Charts
import SwiftUI

/// One saved recording: a chart and min/max/average per reading, with Rename, Delete and
/// Export (R-43, R-44).
struct RecordingSessionView: View {
    let session: RecordingSession
    /// Asked of the list that opened this, which leaves the screen before deleting: deleting
    /// from here let this view redraw with an object SwiftData had already thrown away.
    let onDelete: () -> Void

    @Environment(RecordingService.self) private var recorder
    @Environment(AppSettings.self) private var settings

    @State private var series: [ReadingID: RecordedSeries] = [:]
    @State private var journey = Journey.empty
    @State private var focus = JourneyFocus()
    @State private var hasLoaded = false
    @State private var isRenaming = false
    @State private var isConfirmingDelete = false
    @State private var newName = ""

    var body: some View {
        ReadoutScreen {
            header

            // Where a recording logged coordinates, the first thing worth seeing is where it
            // went — a latitude and a longitude as two traces say almost nothing (R-76).
            if !hasLoaded {
                WaitingLabel(text: "Reading the recording…")
                    .readoutCard()
            }
            if !journey.isEmpty {
                JourneySummaryPanel(journey: journey, duration: session.duration, units: settings.displayUnits)
                    .transition(.blurReplace)
                JourneyPanel(journey: journey, positionCount: positionCount, drawsOn: true, focus: focus)
                    .transition(.blurReplace)
            }

            ForEach(Array(session.tracks.enumerated()), id: \.element.id) { index, track in
                TrackPanel(
                    track: track,
                    series: series[track.reading] ?? .empty,
                    units: settings.displayUnits,
                    duration: session.duration,
                    focus: focus,
                    onSelect: journey.isEmpty ? nil : { elapsed in
                        focus.point = journey.point(atElapsed: elapsed)
                    }
                )
                .arrival(delay: 0.05 * Double(index))
            }

            Text("Each reading is one CSV file: an ISO 8601 timestamp, elapsed seconds, then one column per value in the unit named in its header.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .readableLevels()
                .padding(.top, 4)
        }
        .motion(.readoutSmooth, value: hasLoaded)
        .navigationTitle("Recording")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                let files = recorder.fileURLs(for: session)
                // All of a session's CSV files go out together (R-44).
                ShareLink(items: files) { url in
                    SharePreview(url.lastPathComponent)
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                .disabled(files.isEmpty)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu("More", systemImage: "ellipsis") {
                    Button("Rename", systemImage: "pencil") {
                        newName = session.name
                        isRenaming = true
                    }
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        isConfirmingDelete = true
                    }
                }
            }
        }
        .alert("Rename recording", isPresented: $isRenaming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { recorder.rename(session, to: newName) }
                .disabled(!RecordingService.isValidName(newName))
        }
        .confirmationDialog(
            "Delete this recording?",
            isPresented: $isConfirmingDelete,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                onDelete()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its CSV files are removed from this iPhone. Anything you have already exported is kept.")
        }
        .task(id: session.identifier) {
            // Once is enough: this runs again each time the tab is come back to, and a saved
            // recording does not change.
            if !hasLoaded { await loadSeries() }
        }
    }

    private var header: some View {
        VStack(spacing: 6) {
            Text(session.name)
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
            Text(session.startedAt.formatted(date: .complete, time: .shortened))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Text("\(Duration.seconds(session.duration).formatted(.units(allowed: [.hours, .minutes, .seconds]))) · \(session.rate.summary) · \(RecordingNaming.sampleCountText(session.sampleCount)) · \(session.byteCount.formatted(.byteCount(style: .file)))")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if session.isInterrupted {
                // R-41: the recording stopped because the app went away.
                Label("Interrupted — Readout left the foreground while this was recording.", systemImage: "exclamationmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.top, 2)
            }
        }
        .readoutCard(padding: 18, alignment: .center)
    }

    /// How many positions were recorded, which for a long journey is more than are drawn.
    private var positionCount: Int {
        session.tracks.first { $0.reading == .coordinates }?.sampleCount ?? journey.points.count
    }

    /// Reads the session's CSV files back for the charts. Parsing happens off the main actor
    /// because a long session is tens of thousands of rows.
    private func loadSeries() async {
        let files = session.tracks.map { track in
            (reading: track.reading, url: recorder.store.fileURL(for: track, in: session))
        }
        let parsed = await Task.detached(priority: .userInitiated) {
            var parsed: [ReadingID: RecordedSeries] = [:]
            for file in files {
                guard let series = RecordedSeries(
                    contentsOf: file.url, maximumRows: JourneyBuilder.rows(of: file.reading)
                ) else { continue }
                parsed[file.reading] = series
            }
            return (series: parsed, journey: JourneyBuilder.journey(from: parsed))
        }.value
        // Arrives as one change, so the charts and the route fade in together rather than
        // popping in one after another.
        withReadoutAnimation(.readoutSmooth) {
            series = parsed.series
            journey = parsed.journey
            hasLoaded = true
        }
    }
}

/// One reading inside a session: its chart, then its statistics (R-43).
private struct TrackPanel: View {
    let track: RecordedTrack
    let series: RecordedSeries
    let units: DisplayUnits
    /// How long the whole recording lasted, which every chart of it spans: left to end at its
    /// own last sample, one that went quiet early put the same moment in a different place.
    let duration: TimeInterval
    /// Where on the journey is being looked at, so every chart marks the same moment. Only the
    /// line that does so reads it, or a finger on one chart would redraw them all.
    let focus: JourneyFocus
    /// Set for a recording with a journey in it: dragging along any chart moves the map's marker.
    let onSelect: ((Double) -> Void)?

    @Environment(\.themeAccent) private var accent

    private var descriptor: ReadingDescriptor { track.descriptor }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHeader(title: descriptor.name, symbol: descriptor.symbol) {
                Text(RecordingNaming.sampleCountText(track.sampleCount))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if descriptor.isChartable, !series.isEmpty {
                if let caption = descriptor.chartCaption {
                    Text(caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                chart
                    .transition(.opacity)
            }

            ForEach(Array(descriptor.channels.enumerated()), id: \.offset) { index, channel in
                if let summary = track.channels.indices.contains(index) ? track.channels[index] : nil {
                    ChannelStatsRow(name: descriptor.channels.count > 1 ? channel.name : nil, axis: channel.axis) {
                        // A channel that never had a value — no course while standing still
                        // the whole time — says so rather than showing zeros.
                        statistic("Min", summary.count > 0 ? summary.minimum : nil, channel: channel)
                        statistic("Max", summary.count > 0 ? summary.maximum : nil, channel: channel)
                        statistic("Avg", summary.count > 0 ? summary.mean : nil, channel: channel)
                    }
                }
            }

            Label(track.fileName, systemImage: "tablecells")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .readoutCard(padding: 14)
        .accessibilityElement(children: .contain)
        .accessibilityChartDescriptor(self)
    }

    private var chart: some View {
        let band = yDomain
        let length = max(duration, series.elapsed.last ?? 0, 0.1)
        let axisDigits = ChartScale.digits(digits, over: band.upperBound - band.lowerBound)
        return Chart {
            ForEach(descriptor.chartedChannels, id: \.self) { index in
                let channel = descriptor.channels[index]
                let presentation = channel.unit.presentation(units)
                let points = series.points(channel: index)
                // A line through one point is nothing at all.
                if points.count == 1, let only = points.first {
                    PointMark(
                        x: .value("Seconds", only.elapsed),
                        y: .value(channel.name, presentation.convert(only.value))
                    )
                    .foregroundStyle(channel.axis?.colour ?? accent)
                }
                let breaks = Self.breaks(in: points)
                ForEach(Array(points.enumerated()), id: \.element.id) { position, point in
                    LineMark(
                        x: .value("Seconds", point.elapsed),
                        y: .value(channel.name, presentation.convert(point.value)),
                        // A new line after each silence, so none is drawn across it.
                        series: .value("Channel", "\(channel.name) \(breaks[position])")
                    )
                    .foregroundStyle(channel.axis?.colour ?? accent)
                    .lineStyle(StrokeStyle(lineWidth: 2, dash: channel.axis?.dash ?? []))
                    .interpolationMethod(.monotone)
                }
            }
        }
        .chartOverlay { proxy in ChosenMoment(focus: focus, proxy: proxy) }
        .scrubbable(onSelect)
        .chartXScale(domain: 0...length)
        // The same scale the live chart uses: fitted to the samples rather than reaching down
        // to zero, so a recording of air pressure is a trace and not a straight line (R-43).
        .chartYScale(domain: band)
        .chartXAxis {
            AxisMarks(values: .stride(by: ChartScale.timeStep(for: length))) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let seconds = value.as(Double.self) {
                        // "1:20:00" rather than "4,800 s", which nobody can place on a journey.
                        Text(RecordingNaming.elapsedText(seconds))
                            .font(.caption2)
                            .monospacedDigit()
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(ValueFormatting.decimal(number, digits: axisDigits))
                            .font(.caption2)
                            .monospacedDigit()
                    }
                }
            }
        }
        .chartLegend(.hidden)
        .frame(height: 150)
        .chartTypeSize()
        .accessibilityLabel("\(descriptor.name) over the whole recording")
    }

    /// The band the recorded samples occupy, with a little room above and below.
    private var yDomain: ClosedRange<Double> {
        var lowest = Double.greatestFiniteMagnitude
        var highest = -Double.greatestFiniteMagnitude
        for index in descriptor.chartedChannels {
            let presentation = descriptor.channels[index].unit.presentation(units)
            for point in series.points(channel: index) {
                let value = presentation.convert(point.value)
                guard value.isFinite else { continue }
                lowest = min(lowest, value)
                highest = max(highest, value)
            }
        }
        guard lowest <= highest else { return -1...1 }
        (lowest, highest) = ChartScale.widened(lowest: lowest, highest: highest, digits: digits)
        let padding = (highest - lowest) * 0.15
        return (lowest - padding)...(highest + padding)
    }

    /// How many silences come before each point: a tunnel with no fixes, or an hour on a train
    /// without a step. Measured against the points' own spacing, which grows as they are thinned.
    private static func breaks(in points: [RecordedPoint]) -> [Int] {
        let steps = zip(points, points.dropFirst()).map { $1.elapsed - $0.elapsed }
        let longest = max(JourneyBuilder.longestStep, JourneyBuilder.median(steps) * 5)
        return steps.reduce(into: points.isEmpty ? [] : [0]) { breaks, step in
            breaks.append((breaks.last ?? 0) + (step > longest ? 1 : 0))
        }
    }

    private var digits: Int {
        descriptor.chartedChannels.first.map { descriptor.channels[$0].unit.presentation(units).digits } ?? 1
    }

    private func statistic(_ label: String, _ value: Double?, channel: ReadingChannel) -> some View {
        guard let value else {
            return StatColumn(label: label, text: "—", spoken: "no value recorded")
        }
        // To the one decimal an angle gets, a position is good to eleven kilometres, and all
        // three figures read the same.
        guard descriptor.kind != .coordinates else {
            let text = "\(ValueFormatting.decimal(value, digits: 5))°"
            return StatColumn(label: label, text: text, spoken: text)
        }
        let formatted = ValueFormatting.format(value, unit: channel.unit, units: units)
        return StatColumn(label: label, text: formatted.text, spoken: formatted.spoken)
    }
}

/// The line down a chart at the place on the journey being looked at.
private struct ChosenMoment: View {
    let focus: JourneyFocus
    let proxy: ChartProxy

    var body: some View {
        GeometryReader { geometry in
            if let elapsed = focus.point?.elapsed, let anchor = proxy.plotFrame,
               let x = proxy.position(forX: elapsed) {
                let plot = geometry[anchor]
                Rectangle()
                    .fill(Color.secondary)
                    .frame(width: 1, height: plot.height)
                    .position(x: plot.minX + x, y: plot.midY)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension TrackPanel: @MainActor AXChartDescriptorRepresentable {
    /// The recorded trace as an audio graph, the same as the live chart offers (R-52).
    func makeChartDescriptor() -> AXChartDescriptor {
        var lowest = Double.greatestFiniteMagnitude
        var highest = -Double.greatestFiniteMagnitude
        var longest: Double = 0

        let seriesDescriptors = descriptor.chartedChannels.map { index -> AXDataSeriesDescriptor in
            let channel = descriptor.channels[index]
            let presentation = channel.unit.presentation(units)
            let points = series.points(channel: index).map { point -> AXDataPoint in
                let value = presentation.convert(point.value)
                lowest = min(lowest, value)
                highest = max(highest, value)
                longest = max(longest, point.elapsed)
                return AXDataPoint(x: point.elapsed, y: value)
            }
            return AXDataSeriesDescriptor(name: channel.name, isContinuous: true, dataPoints: points)
        }

        let floor = lowest <= highest ? lowest : 0
        let ceiling = highest > floor ? highest : floor + 1
        let digits = digits
        let symbol = descriptor.chartedChannels.first.map { descriptor.channels[$0].unit.presentation(units).symbol } ?? ""

        // `@Sendable` because VoiceOver keeps these two closures and calls them when it likes,
        // with no promise about the thread.
        return AXChartDescriptor(
            title: descriptor.name,
            summary: descriptor.estimateNote,
            xAxis: AXNumericDataAxisDescriptor(
                title: "Seconds into the recording",
                range: 0...(longest > 0 ? longest : 1),
                gridlinePositions: []
            ) { @Sendable in "\(ValueFormatting.decimal($0, digits: 0)) seconds" },
            yAxis: AXNumericDataAxisDescriptor(
                title: descriptor.name,
                range: floor...ceiling,
                gridlinePositions: []
            ) { @Sendable value in
                "\(ValueFormatting.decimal(value, digits: digits)) \(symbol)"
            },
            series: seriesDescriptors
        )
    }

    func updateChartDescriptor(_ descriptor: AXChartDescriptor) {
        // Rebuilt from the parsed series whenever VoiceOver asks.
    }
}
