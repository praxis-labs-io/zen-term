import AppKit

// A layer shadow fills `shadowPath` under the card, which washes a see-through card, so the card is clipped out at draw time.
final class OutsideShadowView: NSView {
    private let tier: FloatShadow.Tier
    private(set) var color: NSColor
    var outset: CGFloat = 0 { didSet { needsDisplay = true } }
    private var edges: [NSLayoutConstraint] = []
    var cornerRadius: CGFloat = 0 { didSet { needsDisplay = true } }

    init(tier: FloatShadow.Tier) {
        self.tier = tier
        color = FloatShadow.color(tier)
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // Pins the view around `card` with the room the theme's shadow needs, and again after a theme change.
    func surround(_ card: NSView) {
        NSLayoutConstraint.deactivate(edges)
        outset = FloatShadow.room(tier, on: Theme.current.chrome.background)
        edges = [
            leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: -outset),
            trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: outset),
            topAnchor.constraint(equalTo: card.topAnchor, constant: -outset),
            bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: outset),
        ]
        NSLayoutConstraint.activate(edges)
    }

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
        let cast = FloatShadow.cast(tier, on: Theme.current.chrome.background)
        context.setShadow(offset: cast.offset, blur: cast.blur * FloatShadow.contextBlurScale, color: color.cgColor)
        // swiftlint:disable:next raw_alpha - the card is clipped out, so only the fill's full opacity sets the shadow strength
        context.setFillColor(color.withAlphaComponent(1).cgColor)
        context.addPath(path)
        context.fillPath()
        context.restoreGState()
    }
}
