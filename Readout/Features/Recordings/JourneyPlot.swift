import SwiftUI

/// The route drawn from its own positions, with a scale bar, its two ends and the place being
/// looked at (R-76, R-90). Needs no map and no network (R-59).
struct JourneyPlot: View {
    let journey: Journey
    let metric: ReadingID?
    let selected: JourneyPoint?
    /// The end of a journey still being recorded is where the phone is, not where it finished.
    var isLive = false
    var drawsOn = false
    let onSelect: (JourneyPoint) -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.themeAccent) private var accent
    @State private var progress: CGFloat = 1
    @State private var showsEnd = true

    var body: some View {
        GeometryReader { geometry in
            let layout = RoutePlot.layout(journey.route, in: geometry.size, inset: 30)
            ZStack {
                if let layout, layout.points.count > 1 {
                    line(layout)
                        // Uncovered from its start, so the whole line draws itself on whatever
                        // colours it is in.
                        .mask {
                            RouteLine(points: layout.points)
                                .trim(from: 0, to: progress)
                                .stroke(style: StrokeStyle(lineWidth: 16, lineCap: .round, lineJoin: .round))
                        }
                }
                Canvas { context, size in
                    guard let layout, let first = layout.points.first else { return }
                    drawScaleBar(context, size: size, metresPerPoint: layout.metresPerPoint)
                    mark(context, at: first, colour: .green)
                    // The end is marked once the line has reached it.
                    let last = layout.points.count > 1 && showsEnd ? layout.points.last : nil
                    if let last { mark(context, at: last, colour: isLive ? accent : .red) }
                    // Named, because green and red are one colour to a good many people.
                    let startIsLower = last.map { first.y > $0.y } ?? false
                    label(context, "Start", at: first, below: startIsLower, in: size)
                    if let last { label(context, isLive ? "Now" : "End", at: last, below: !startIsLower, in: size) }
                    // Found by its time: a growing journey is thinned, and the very point that
                    // was chosen may have gone.
                    if let selected, let point = journey.point(atElapsed: selected.elapsed),
                       let index = journey.points.firstIndex(where: { $0.id == point.id }),
                       layout.points.indices.contains(index) {
                        mark(context, at: layout.points[index], colour: accent, radius: 9)
                    }
                }
            }
            .contentShape(.rect)
            .onTapGesture { location in
                guard let layout else { return }
                let nearest = layout.points.indices.min {
                    distance(layout.points[$0], location) < distance(layout.points[$1], location)
                }
                if let nearest { onSelect(journey.points[nearest]) }
            }
        }
        .onAppear {
            guard drawsOn, !UIAccessibility.isReduceMotionEnabled else { return }
            progress = 0
            showsEnd = false
            withAnimation(.easeInOut(duration: 1.4).delay(0.15)) {
                progress = 1
            } completion: {
                withAnimation(.readoutSpring) { showsEnd = true }
            }
        }
    }

    private func line(_ layout: RoutePlot.Layout) -> some View {
        let palette = JourneyPalette(scheme: scheme)
        let stretches = journey.stretches(colouredBy: metric, isGrowing: isLive)
        return Canvas { context, _ in
            for stretch in stretches {
                var path = Path()
                path.addLines(Array(layout.points[stretch.range]))
                let colour = metric == nil ? accent : stretch.level.map(palette.colour) ?? palette.missing
                context.stroke(path, with: .color(stretch.isGap ? palette.missing : colour), style: StrokeStyle(
                    lineWidth: stretch.isGap ? 2 : 4,
                    lineCap: stretch.isGap ? .butt : .round,
                    lineJoin: .round,
                    dash: stretch.isGap ? [4, 4] : []
                ))
            }
        }
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }

    /// A filled dot with a ring round it, so it reads against the line and the backdrop.
    private func mark(_ context: GraphicsContext, at point: CGPoint, colour: Color, radius: CGFloat = 6) {
        let outer = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
        context.fill(Path(ellipseIn: outer), with: .color(.white))
        let inner = outer.insetBy(dx: 2.5, dy: 2.5)
        context.fill(Path(ellipseIn: inner), with: .color(colour))
    }

    /// A word beside an end of the route, kept inside the plot.
    private func label(_ context: GraphicsContext, _ text: String, at point: CGPoint, below: Bool, in size: CGSize) {
        let resolved = context.resolve(Text(text).font(.caption2.weight(.semibold)).foregroundStyle(.primary))
        let measured = resolved.measure(in: size)
        let x = min(max(point.x, measured.width / 2 + 6), size.width - measured.width / 2 - 6)
        let drop = 10 + measured.height / 2
        let reach = drop + measured.height / 2
        let isBelow = below ? point.y + reach < size.height : point.y - reach < 0
        context.draw(resolved, at: CGPoint(x: x, y: point.y + (isBelow ? drop : -drop)))
    }

    private func drawScaleBar(_ context: GraphicsContext, size: CGSize, metresPerPoint: Double) {
        guard let bar = RoutePlot.scaleBar(
            metresPerPoint: metresPerPoint,
            maximumWidth: max(size.width * 0.35, 1)
        ) else { return }

        let y = size.height - 18
        let left = 14.0
        var rule = Path()
        rule.move(to: CGPoint(x: left, y: y))
        rule.addLine(to: CGPoint(x: left + bar.width, y: y))
        rule.move(to: CGPoint(x: left, y: y - 4))
        rule.addLine(to: CGPoint(x: left, y: y + 4))
        rule.move(to: CGPoint(x: left + bar.width, y: y - 4))
        rule.addLine(to: CGPoint(x: left + bar.width, y: y + 4))
        context.stroke(rule, with: .color(.secondary), lineWidth: 1.5)

        context.draw(
            Text(Self.scaleText(bar.metres)).font(.caption2).foregroundStyle(.secondary),
            at: CGPoint(x: left, y: y - 12),
            anchor: .bottomLeading
        )
    }

    /// The scale bar's own label stays metric: it measures the drawing, not a reading, and a
    /// round 500 m becomes an unround 1,640 ft.
    private static func scaleText(_ metres: Double) -> String {
        metres >= 1_000
            ? "\(ValueFormatting.decimal(metres / 1_000, digits: metres.truncatingRemainder(dividingBy: 1_000) == 0 ? 0 : 1)) km"
            : "\(ValueFormatting.decimal(metres, digits: metres < 1 ? 1 : 0)) m"
    }
}

/// The track as a shape, so it can be drawn on with `trim`.
struct RouteLine: Shape {
    let points: [CGPoint]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addLines(points)
        return path
    }
}
