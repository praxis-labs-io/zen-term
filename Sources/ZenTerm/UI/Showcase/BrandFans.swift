import CoreGraphics

// Two fans of glass cards, hinged off the sides of the window. They open from its foot, and light climbs them to the icon.
struct BrandFans {
    private typealias Enter = Motion.Brand.Enter
    private typealias Leave = Motion.Brand.Leave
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
    // How much further the fans turn as they leave, which takes them off the window.
    private static let drop = 0.55
    private static let eye = 1400.0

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

    // The top card of each fan is in front. Once the screen leaves, the fans close and those two land on `panels`, which
    // are in the window's own coordinates, the left fan's first.
    func cards(
        _ beat: Motion.Brand, lit: Double, leave: Motion.Brand? = nil, panels: [CGRect] = []
    ) -> [GlassCard] {
        let last = Double(Self.count - 1)
        let closed = leave?.progress(0, Leave.furl) ?? 0
        let open = beat.progress(Enter.open, Enter.openSpan, curve: .unfold) * (1 - closed)
        let spread = Motion.Brand.mix(Self.furled, 1, open)
        let climbed = beat.progress(Enter.climb, Enter.climbSpan)
        let drift = beat.reduced ? 0 : sin((beat.age - Enter.climb - Enter.climbSpan) * 0.5) * Self.wander * climbed
        let light = Motion.Brand.mix(last, lit + drift, climbed)
        let time = beat.reduced ? 0 : beat.age
        var cards = (0..<Self.count).flatMap { index in
            let place = Double(index)
            let turned = end * (2 * (1 - place / last) * spread - 1) - Self.drop * closed
            let angle = turned - Self.corner + sin(time * 0.5 + place * 0.55) * 0.004
            let distance = (light - place) * Self.lightFalloff
            let glint = GlassCard.Light(distance: distance, glow: max(Self.dimmest, exp(-distance * distance * 0.2)))
            return [-1.0, 1].map { side in
                GlassCard(
                    center: center(angle, side: side), size: CGSize(width: card + runsOn, height: card * Self.ratio),
                    angle: angle, isMirrored: side < 0, light: glint)
            }
        }
        guard let leave else { return cards }
        for (index, (panel, beat)) in zip(panels, Leave.cards).enumerated() {
            cards[index] = landing(cards[index], on: panel, leave, from: beat)
        }
        return cards
    }

    // The card rises toward the viewer on its way over, then fades out where it lands.
    private func landing(_ card: GlassCard, on panel: CGRect, _ leave: Motion.Brand, from beat: Double) -> GlassCard {
        let gone = leave.sprung(beat, over: 0.52, damping: 0.84, thrown: 0.35)
        let near = min(1, max(0, gone))
        let lift = Self.eye / (Self.eye - 240 * near * (1 - near))
        func pass(_ from: CGFloat, _ to: CGFloat) -> CGFloat { Motion.Brand.mix(from, to, gone) * lift }
        var card = card
        card.center = CGPoint(
            x: pass(card.center.x, panel.midX - size.width / 2), y: pass(card.center.y, panel.midY - size.height / 2))
        card.size = CGSize(width: pass(card.size.width, panel.width), height: pass(card.size.height, panel.height))
        card.angle *= 1 - gone
        card.light.distance = Motion.Brand.mix(card.light.distance, 0.4, near)
        card.light.glow = Motion.Brand.mix(card.light.glow, 0.8, near) * (1 - 0.6 * leave.progress(beat + 0.4, 0.4))
        card.light.halo = 0.4 * near
        card.opacity = 1 - leave.progress(beat + 0.6, 0.2)
        return card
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
