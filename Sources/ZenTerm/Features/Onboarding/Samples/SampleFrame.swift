import AppKit

// The app's window as an example shows it: one lit, see-through surface with the example's parts on it.
// It clips what slides or assembles inside it, and never moves with it.
final class SampleFrame: NSView, ThemeReapplying {
    private static let radius = ChromeMetrics.Radius.surface + ChromeMetrics.windowGutter
    private static let translucency: Float = 0.7

    private let shadowView = OutsideShadowView(tier: .float)
    private let surface = NSView()
    private let glass = CAGradientLayer()
    private let glow = CAGradientLayer()
    private let edge = CAGradientLayer()
    private let edgeShape = CAShapeLayer()

    init(_ parts: [NSView]) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        surface.wantsLayer = true
        surface.layer?.cornerRadius = Self.radius
        surface.layer?.masksToBounds = true
        glass.opacity = Self.translucency
        glow.type = .radial
        glow.startPoint = .zero
        glow.endPoint = CGPoint(x: 0.7, y: 0.9)
        edgeShape.fillColor = nil
        edgeShape.strokeColor = CGColor(gray: 1, alpha: 1)
        edgeShape.lineWidth = ChromeMetrics.Border.width
        edge.locations = [0.4, 1]
        edge.mask = edgeShape
        for layer in [glass, glow, edge] { surface.layer?.addSublayer(layer) }
        for part in parts { surface.addSubview(part) }
        shadowView.cornerRadius = Self.radius
        shadowView.outset = FloatShadow.Tier.float.reach
        place(shadowView, outset: FloatShadow.Tier.float.reach)
        place(surface, outset: 0)
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in [glass, glow, edge, edgeShape] { layer.frame = surface.bounds }
        let inset = ChromeMetrics.Border.width / 2
        let line = surface.bounds.insetBy(dx: inset, dy: inset)
        edgeShape.path = NSBezierPath(roundedRect: line, xRadius: Self.radius, yRadius: Self.radius).cgPath
        CATransaction.commit()
    }

    func reapplyTheme() {
        let chrome = Theme.current.chrome
        shadowView.reapplyTheme()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glass.colors = [chrome.raised(.modal).cgColor, chrome.raised(.overlay).cgColor]
        glow.colors = [
            chrome.tint(chrome.accent, alpha: ChromeTheme.hairline).cgColor,
            chrome.tint(chrome.accent, alpha: 0).cgColor,
        ]
        let light = chrome.background.isDark ? chrome.fill(alpha: ChromeTheme.divider) : chrome.raised(.overlay)
        edge.colors = [chrome.fill(alpha: 0).cgColor, light.cgColor]
        CATransaction.commit()
    }

    private func place(_ view: NSView, outset: CGFloat) {
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: leadingAnchor, constant: -outset),
            view.trailingAnchor.constraint(equalTo: trailingAnchor, constant: outset),
            view.topAnchor.constraint(equalTo: topAnchor, constant: -outset),
            view.bottomAnchor.constraint(equalTo: bottomAnchor, constant: outset),
        ])
    }
}
