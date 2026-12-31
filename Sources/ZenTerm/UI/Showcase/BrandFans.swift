import CoreGraphics

// Two fans of glass cards, hinged off the sides of the window. They open from its foot, and light climbs them to the icon.
struct BrandFans {
    private typealias Enter = Motion.Brand.Enter
    static let count = 10
    private static let designSize = CGSize(width: 1040, height: 768)
    private static let ratio = 0.56
    private static let furled = 0.05
    private static let lightFalloff = 1.4
    private static let dimmest = 0.1
    private static let wander = 0.7
    // A card hangs below the corner that is level with the icon, so the light rests a little further up.
    private static let hang = 1.1
    private static let corner = atan(ratio)

    private let size: CGSize
    private let iconY: CGFloat
    private let card: Double
    private let runsOn: Double
    private let reach: Double
    private let outside: Double
    private let end: Double

    init(size: CGSize, iconY: CGFloat) {
        self.size = size
        self.iconY = iconY
        let scale = min(size.width / Self.designSize.width, size.height / Self.designSize.height)
        card = 560 * scale
        runsOn = 220 * scale
        reach = card * hypot(1, Self.ratio)
        outside = reach - 210 * scale
        end = acos(outside / reach)
    }

    // The card whose end is level with `y`, counted down from the top one.
    func card(at y: CGFloat) -> Double {
        let angle = asin(min(1, max(-1, (iconY - y) / reach)))
        let last = Double(Self.count - 1)
        return min(last - 1, max(0.5, last * (1 - angle / end) / 2 - Self.hang))
    }

    // The top card of each fan is in front.
    func cards(_ beat: Motion.Brand, lit: Double) -> [GlassCard] {
        let last = Double(Self.count - 1)
        let spread = Motion.Brand.mix(Self.furled, 1, beat.progress(Enter.open, Enter.openSpan, curve: .unfold))
        let climbed = beat.progress(Enter.climb, Enter.climbSpan)
        let drift = beat.reduced ? 0 : sin((beat.age - Enter.climb - Enter.climbSpan) * 0.5) * Self.wander * climbed
        let light = Motion.Brand.mix(last, lit + drift, climbed)
        let time = beat.reduced ? 0 : beat.age
        return (0..<Self.count).flatMap { index in
            let place = Double(index)
            let turned = end * (2 * (1 - place / last) * spread - 1)
            let angle = turned - Self.corner + sin(time * 0.5 + place * 0.55) * 0.004
            let distance = (light - place) * Self.lightFalloff
            let glint = GlassCard.Light(distance: distance, glow: max(Self.dimmest, exp(-distance * distance * 0.2)))
            return [-1.0, 1].map { side in
                GlassCard(
                    center: center(angle, side: side), size: CGSize(width: card + runsOn, height: card * Self.ratio),
                    angle: angle, isMirrored: side < 0, light: glint)
            }
        }
    }

    // The hinge holds the card's lower corner, and the card runs on past it.
    private func center(_ angle: Double, side: Double) -> CGPoint {
        let (c, s) = (cos(angle), sin(angle))
        let along = runsOn - (card + runsOn) / 2
        let up = card * Self.ratio / 2
        return CGPoint(
            x: side * (size.width / 2 + outside + along * c + up * s),
            y: iconY - size.height / 2 + along * s - up * c)
    }
}
