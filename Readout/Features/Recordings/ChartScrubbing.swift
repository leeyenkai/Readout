import Charts
import SwiftUI
import UIKit

extension View {
    /// Lets a finger run along a chart, or tap it, and reports the x value under it (R-90).
    ///
    /// Charts has its own way of doing this, but inside a pushed screen a drag to the right is
    /// also iOS's swipe back, and it wins: somebody following their journey along the chart was
    /// returned to the list instead. This one goes first, and leaves up and down to the page.
    func scrubbable(_ onScrub: ((Double) -> Void)?) -> some View {
        chartOverlay { proxy in
            GeometryReader { geometry in
                if let onScrub, let anchor = proxy.plotFrame {
                    let plot = geometry[anchor]
                    let report = { (location: CGPoint) in
                        // Held inside the plot, so running off its end stays at the end.
                        let x = min(max(location.x - plot.minX, 0), plot.width)
                        if let value = proxy.value(atX: x, as: Double.self) { onScrub(value) }
                    }
                    Color.clear
                        .contentShape(.rect)
                        .onTapGesture(perform: report)
                        .gesture(SidewaysDrag(onMove: report))
                        // The chart beneath has its own audio graph.
                        .accessibilityHidden(true)
                }
            }
        }
    }
}

/// A drag that only starts sideways, and that the swipe back has to wait for.
private struct SidewaysDrag: UIGestureRecognizerRepresentable {
    let onMove: (CGPoint) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recogniser = UIPanGestureRecognizer()
        recogniser.maximumNumberOfTouches = 1
        recogniser.delegate = context.coordinator
        return recogniser
    }

    func handleUIGestureRecognizerAction(_ recogniser: UIPanGestureRecognizer, context: Context) {
        guard recogniser.state == .began || recogniser.state == .changed else { return }
        onMove(context.converter.localLocation)
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recogniser: UIGestureRecognizer) -> Bool {
            guard let pan = recogniser as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y)
        }

        /// Scrolling is not kept waiting: an upward drag fails this one at once anyway, and
        /// the page should move the moment it is pushed.
        func gestureRecognizer(
            _ recogniser: UIGestureRecognizer,
            shouldBeRequiredToFailBy other: UIGestureRecognizer
        ) -> Bool {
            other is UIPanGestureRecognizer && !(other.view is UIScrollView)
        }
    }
}
