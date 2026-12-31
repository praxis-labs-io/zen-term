import AppKit

// The part of a shared light that one piece of glass shows. Only its layers' positions ever change.
final class LitGlassLight {
    enum Reach {
        case card, tile

        fileprivate var scale: CGFloat { self == .card ? 0.7 : 0.45 }
    }

    private static let poolSize = CGSize(width: 520, height: 440)
    private static let shineSize = CGSize(width: 680, height: 520)
    private static let coreSize = CGSize(width: 180, height: 140)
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
        pool = spot(Self.poolSize)
        shine = spot(Self.shineSize)
        core = spot(Self.coreSize)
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
