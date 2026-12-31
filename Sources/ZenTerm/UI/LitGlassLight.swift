import AppKit

// The part of a shared light that one piece of glass shows. Only its layers' positions ever change.
final class LitGlassLight {
    private typealias Size = ChromeMetrics.GlassLight

    enum Reach {
        case card, tile

        fileprivate var scale: CGFloat { self == .card ? Size.cardScale : Size.tileScale }
    }

    // The sheen's direction, 35 degrees off vertical.
    static let slant = CGVector(dx: sin(35 * CGFloat.pi / 180), dy: cos(35 * CGFloat.pi / 180))

    let reach: Reach
    let pool: CAGradientLayer
    let shine: CAGradientLayer
    private let core: CAGradientLayer

    init(_ reach: Reach) {
        self.reach = reach
        func spot(_ size: CGSize) -> CAGradientLayer {
            let spot = CAGradientLayer()
            spot.type = .radial
            spot.startPoint = CGPoint(x: 0.5, y: 0.5)
            spot.endPoint = CGPoint(x: 1, y: 1)
            spot.bounds.size = CGSize(width: size.width * reach.scale, height: size.height * reach.scale)
            return spot
        }
        pool = spot(Size.pool)
        shine = spot(Size.shine)
        core = spot(Size.core)
        core.position = CGPoint(x: shine.bounds.midX, y: shine.bounds.midY)
        shine.addSublayer(core)
    }

    func place(at point: CGPoint) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pool.position = point
        shine.position = point
        CATransaction.commit()
    }

    func tint(_ palette: LitGlassPalette) {
        for (spot, color) in [(pool, palette.pool), (shine, palette.shine), (core, palette.core)] {
            guard let clear = color.cgColor.copy(alpha: 0) else { continue }
            spot.colors = [color.cgColor, clear]
        }
    }
}
