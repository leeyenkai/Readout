import SwiftUI

/// The shades a route is drawn in, from its lowest value to its highest (R-90).
///
/// One colour getting stronger, not a rainbow: which of two shades is "more" can be seen without
/// a key, by somebody who cannot tell red from green as well. Magenta because nothing else on a
/// map is — a blue route disappears along a lake. The strong end is the dark one on a light
/// background and the bright one on a dark background.
struct JourneyPalette {
    let scheme: ColorScheme

    private var anchors: (low: Color, middle: Color, high: Color) {
        scheme == .dark
            ? (Color(hex: 0xB04C88), Color(hex: 0xEC78B6), Color(hex: 0xFFDDEE))
            : (Color(hex: 0xDB68A5), Color(hex: 0xB02873), Color(hex: 0x4E0730))
    }

    func colour(_ level: Double) -> Color {
        let level = min(max(level, 0), 1)
        return level < 0.5
            ? anchors.low.mix(with: anchors.middle, by: level * 2, in: .perceptual)
            : anchors.middle.mix(with: anchors.high, by: level * 2 - 1, in: .perceptual)
    }

    /// A reading with nothing to say, as distinct from one with a low value.
    var missing: Color { Color.gray }

    /// Drawn under the line, so a pale shade still reads against snow and a dark one at night.
    var casing: Color { scheme == .dark ? .black.opacity(0.65) : .white.opacity(0.9) }

    var key: LinearGradient {
        let steps = Journey.shades
        return LinearGradient(
            colors: (0..<steps).map { colour(Double($0) / Double(steps - 1)) },
            startPoint: .leading, endPoint: .trailing
        )
    }
}
