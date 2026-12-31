import CoreGraphics

// One sheet of frosted glass, in points from the middle of its stage with y down.
struct GlassCard {
    // `distance` counts cards from the brightest one. `glow` and `halo` run from 0 to 1.
    struct Light {
        var distance: Double
        var glow: Double
        var halo = 0.0
    }

    var center: CGPoint
    var size: CGSize
    var angle: Double
    var isMirrored = false
    var light: Light
    var opacity = 1.0

    var reach: CGFloat { light.halo > 0 ? 130 : 70 }

    private func box(reach: CGFloat) -> CGRect {
        let across = size.width / 2 + reach
        let down = size.height / 2 + reach
        let (c, s) = (abs(cos(angle)), abs(sin(angle)))
        let half = CGSize(width: c * across + s * down, height: s * across + c * down)
        return CGRect(
            x: center.x - half.width, y: center.y - half.height, width: half.width * 2, height: half.height * 2)
    }

    // The shader frosts a card where the ones before it cover it, so it checks no others.
    static func covers(_ cards: [GlassCard]) -> [[Int]] {
        let solid = cards.map { $0.box(reach: 0) }
        return cards.indices.map { index in
            let whole = cards[index].box(reach: cards[index].reach)
            return (0..<index).filter { solid[$0].intersects(whole) }
        }
    }
}
