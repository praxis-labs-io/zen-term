import AppKit
import TerminalKit

// The light from above and shade at the foot that every chip shares: a process chip and a machine's emblem.
enum ChipSheen {
    // An emblem's tile is several chips tall, where the chip's short ramps read as a band, so its ramps run longer and lighter.
    enum Spread { case chip, tile }

    // On a light ground a chip's full foot shade reads as dirt, where a dark ground absorbs it.
    static let lightChipFoot: CGFloat = 0.05

    // Each half fades to its own clear: one ramp from white to black lightens through grey.
    static func colors(_ spread: Spread, on background: TerminalColor) -> [CGColor] {
        let alphas: [(white: CGFloat, alpha: CGFloat)] =
            switch spread {
            case .chip: [(1, 0.15), (1, 0), (0, 0), (0, background.isDark ? 0.15 : lightChipFoot)]
            case .tile: [(1, 0.14), (1, 0.05), (1, 0), (0, 0), (0, 0.05), (0, 0.14)]
            }
        // swiftlint:disable:next hardcoded_color - the sheen is light and shade over a brand fill, the same on every theme
        return alphas.map { NSColor(white: $0.white, alpha: $0.alpha).cgColor }
    }

    private static func stops(_ spread: Spread) -> [NSNumber] {
        switch spread {
        case .chip: [0, 0.45, 0.5, 1]
        case .tile: [0, 0.3, 0.6, 0.6, 0.82, 1]
        }
    }

    // Radians the light leans left of straight above.
    private static func tilt(_ spread: Spread) -> CGFloat {
        switch spread {
        case .chip: 12 * .pi / 180
        case .tile: 0
        }
    }

    static func shape(_ layer: CAGradientLayer, _ spread: Spread) {
        layer.colors = colors(spread, on: Theme.current.chrome.background)
        layer.locations = stops(spread)
        let reach = CGVector(dx: sin(tilt(spread)) / 2, dy: cos(tilt(spread)) / 2)
        layer.startPoint = CGPoint(x: 0.5 - reach.dx, y: 0.5 + reach.dy)
        layer.endPoint = CGPoint(x: 0.5 + reach.dx, y: 0.5 - reach.dy)
    }
}
