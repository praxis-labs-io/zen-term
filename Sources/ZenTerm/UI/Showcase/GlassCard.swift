import CoreGraphics

// One sheet of frosted glass, in points from the middle of its stage with y down. In a list, a card is frosted where the
// cards before it cover it.
struct GlassCard {
    // `distance` counts cards from the brightest one, and slides the glint along the edge. `glow` lights the glass and
    // `halo` the air around it, each from 0 to 1.
    struct Light {
        var distance: Double
        var glow: Double
        var halo = 0.0
    }

    var center: CGPoint
    var size: CGSize
    var angle: Double
    // Turns the card over left to right, which puts its lit side on the other edge.
    var isMirrored = false
    var light: Light
    var opacity = 1.0

    // How far past its edge the card draws its halo or its shadow.
    var reach: CGFloat { light.halo > 0 ? 130 : 70 }

    private func box(reach: CGFloat) -> CGRect {
        let across = size.width / 2 + reach
        let down = size.height / 2 + reach
        let (c, s) = (abs(cos(angle)), abs(sin(angle)))
        let half = CGSize(width: c * across + s * down, height: s * across + c * down)
        return CGRect(
            x: center.x - half.width, y: center.y - half.height, width: half.width * 2, height: half.height * 2)
    }

    // For each card, the ones before it that can cover it, so the shader checks no others.
    static func covers(_ cards: [GlassCard]) -> [[Int]] {
        let solid = cards.map { $0.box(reach: 0) }
        return cards.indices.map { index in
            let whole = cards[index].box(reach: cards[index].reach)
            return (0..<index).filter { solid[$0].intersects(whole) }
        }
    }
}
