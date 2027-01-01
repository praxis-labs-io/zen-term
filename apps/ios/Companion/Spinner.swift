import SwiftUI

/// ZenTerm's ring of dots, for something still going on. It is a still dot under Reduce Motion.
struct Spinner: View {
    static let side: CGFloat = 13

    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let ringRadius: CGFloat = 5
    private static let dotSide: CGFloat = 2.25
    private static let dotCount = 8
    private static let stepsPerSecond = 10.0

    var body: some View {
        Group {
            if reduceMotion {
                Circle().fill(theme.working).frame(width: 7, height: 7)
            } else {
                TimelineView(.animation(minimumInterval: 1 / Self.stepsPerSecond)) { timeline in
                    ring(lit: Int(timeline.date.timeIntervalSinceReferenceDate * Self.stepsPerSecond) % Self.dotCount)
                }
            }
        }
        .frame(width: Self.side, height: Self.side)
        .accessibilityHidden(true)
    }

    /// The time picks the lit dot, because a repeating animation would also slow the ring's moves from place to place.
    private func ring(lit: Int) -> some View {
        Canvas { context, size in
            for dot in 0..<Self.dotCount {
                let angle = 2 * Double.pi * Double(dot) / Double(Self.dotCount) - Double.pi / 2
                let center = CGPoint(
                    x: size.width / 2 + Self.ringRadius * cos(angle), y: size.height / 2 + Self.ringRadius * sin(angle))
                let behind = (lit - dot + Self.dotCount) % Self.dotCount
                context.opacity = tail[min(behind, tail.count - 1)]
                context.fill(
                    Path(
                        ellipseIn: CGRect(
                            x: center.x - Self.dotSide / 2, y: center.y - Self.dotSide / 2, width: Self.dotSide,
                            height: Self.dotSide)),
                    with: .color(theme.working))
            }
        }
    }

    private var tail: [Double] { theme.isDark ? [1, 0.7, 0.45, 0.2] : [1, 0.78, 0.56, 0.32] }
}
