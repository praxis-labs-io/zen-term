import AppKit

// A card one gutter inside the window: `Radius.surface` on every corner but one in a window corner, which stays concentric.
struct CardCorners: Equatable {
    struct Mask: OptionSet, Equatable {
        let rawValue: Int
        static let topLeft = Mask(rawValue: 1 << 0)
        static let topRight = Mask(rawValue: 1 << 1)
        static let bottomLeft = Mask(rawValue: 1 << 2)
        static let bottomRight = Mask(rawValue: 1 << 3)
        static let all: Mask = [.topLeft, .topRight, .bottomLeft, .bottomRight]
    }

    var inWindowCorner: Mask = []

    // Frames land on half points on a Retina screen, so an edge one gutter in can measure a fraction off.
    private static let edgeTolerance: CGFloat = 1

    static func inWindowCorners(of card: CGRect, in window: CGRect, gutter: CGFloat) -> Mask {
        func atGutter(_ distance: CGFloat) -> Bool { abs(distance - gutter) < edgeTolerance }
        let left = atGutter(card.minX - window.minX)
        let right = atGutter(window.maxX - card.maxX)
        let bottom = atGutter(card.minY - window.minY)
        let top = atGutter(window.maxY - card.maxY)
        var mask: Mask = []
        if top && left { mask.insert(.topLeft) }
        if top && right { mask.insert(.topRight) }
        if bottom && left { mask.insert(.bottomLeft) }
        if bottom && right { mask.insert(.bottomRight) }
        return mask
    }

    static func of(_ view: NSView) -> CardCorners {
        guard let content = view.window?.contentView else { return CardCorners() }
        return CardCorners(
            inWindowCorner: inWindowCorners(
                of: view.convert(view.bounds, to: nil), in: content.convert(content.bounds, to: nil),
                gutter: ChromeMetrics.windowGutter))
    }

    // A card far from the window corner still reads as a card, so the concentric result has a floor.
    static var windowCornerRadius: CGFloat {
        max(ChromeMetrics.Radius.control, WindowCorner.radius - ChromeMetrics.windowGutter)
    }

    func radius(at corner: Mask) -> CGFloat {
        inWindowCorner.contains(corner) ? Self.windowCornerRadius : ChromeMetrics.Radius.surface
    }

    // Always four curves, square ones included, so a path animates between any two of them.
    func path(in rect: CGRect, inset: CGFloat = 0, flipped: Bool, square: Bool = false) -> CGPath {
        let box = rect.insetBy(dx: inset, dy: inset)
        let limit = max(0, min(box.width, box.height) / 2)
        func radius(_ corner: Mask) -> CGFloat {
            square ? 0 : min(max(0, self.radius(at: corner) - inset), limit)
        }
        let (lowLeft, lowRight, highLeft, highRight): (Mask, Mask, Mask, Mask) =
            flipped
            ? (.topLeft, .topRight, .bottomLeft, .bottomRight)
            : (.bottomLeft, .bottomRight, .topLeft, .topRight)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: box.minX + radius(lowLeft), y: box.minY))
        Self.addCorner(
            to: path, at: CGPoint(x: box.maxX, y: box.minY), radius: radius(lowRight), from: (-1, 0), to: (0, 1))
        Self.addCorner(
            to: path, at: CGPoint(x: box.maxX, y: box.maxY), radius: radius(highRight), from: (0, -1), to: (-1, 0))
        Self.addCorner(
            to: path, at: CGPoint(x: box.minX, y: box.maxY), radius: radius(highLeft), from: (1, 0), to: (0, -1))
        Self.addCorner(
            to: path, at: CGPoint(x: box.minX, y: box.minY), radius: radius(lowLeft), from: (0, 1), to: (1, 0))
        path.closeSubpath()
        return path
    }

    // The cubic that best fits a quarter circle puts its handles this fraction of the radius from the ends.
    private static let arcHandle: CGFloat = 0.5523

    private static func addCorner(
        to path: CGMutablePath, at corner: CGPoint, radius: CGFloat,
        from incoming: (CGFloat, CGFloat), to outgoing: (CGFloat, CGFloat)
    ) {
        let start = CGPoint(x: corner.x + incoming.0 * radius, y: corner.y + incoming.1 * radius)
        let end = CGPoint(x: corner.x + outgoing.0 * radius, y: corner.y + outgoing.1 * radius)
        let handle = radius * (1 - arcHandle)
        path.addLine(to: start)
        path.addCurve(
            to: end,
            control1: CGPoint(x: corner.x + incoming.0 * handle, y: corner.y + incoming.1 * handle),
            control2: CGPoint(x: corner.x + outgoing.0 * handle, y: corner.y + outgoing.1 * handle))
    }

    // A layer's min-Y corners sit at the bottom of an unflipped view and at the top of a flipped one.
    static func layerCorners(_ mask: Mask, flipped: Bool) -> CACornerMask {
        let pairs: [(Mask, CACornerMask, CACornerMask)] = [
            (.topLeft, .layerMinXMaxYCorner, .layerMinXMinYCorner),
            (.topRight, .layerMaxXMaxYCorner, .layerMaxXMinYCorner),
            (.bottomLeft, .layerMinXMinYCorner, .layerMinXMaxYCorner),
            (.bottomRight, .layerMaxXMinYCorner, .layerMaxXMaxYCorner),
        ]
        var corners: CACornerMask = []
        for (corner, unflipped, flippedCorner) in pairs where mask.contains(corner) {
            corners.insert(flipped ? flippedCorner : unflipped)
        }
        return corners
    }

    func clip(_ layer: CALayer, flipped: Bool) {
        let mask = layer.mask as? CAShapeLayer ?? CAShapeLayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.frame = layer.bounds
        mask.path = path(in: layer.bounds, flipped: flipped)
        layer.mask = mask
        CATransaction.commit()
    }
}
