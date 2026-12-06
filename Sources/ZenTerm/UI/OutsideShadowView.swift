import AppKit

// A layer shadow fills `shadowPath` under the card, which washes a see-through card, so the card is clipped out at draw time.
final class OutsideShadowView: NSView {
    private let tier: FloatShadow.Tier
    private(set) var color: NSColor
    var outset: CGFloat = 0 { didSet { needsDisplay = true } }
    var cornerRadius: CGFloat = 0 { didSet { needsDisplay = true } }
    private let blur: CGFloat
    private let offset: NSSize

    init(tier: FloatShadow.Tier) {
        self.tier = tier
        color = FloatShadow.color(tier)
        blur = tier.contextBlur
        offset = tier.offset
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func reapplyTheme() {
        color = FloatShadow.color(tier)
        needsDisplay = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let card = bounds.insetBy(dx: outset, dy: outset)
        guard card.width > 0, card.height > 0 else { return }
        let radius = min(cornerRadius, card.width / 2, card.height / 2)
        let path = CGPath(
            roundedRect: card, cornerWidth: radius, cornerHeight: radius, transform: nil)

        context.saveGState()
        context.addRect(bounds)
        context.addPath(path)
        context.clip(using: .evenOdd)
        context.setShadow(offset: offset, blur: blur, color: color.cgColor)
        // swiftlint:disable:next raw_alpha - the card is clipped out, so only the fill's full opacity sets the shadow strength
        context.setFillColor(color.withAlphaComponent(1).cgColor)
        context.addPath(path)
        context.fillPath()
        context.restoreGState()
    }
}
