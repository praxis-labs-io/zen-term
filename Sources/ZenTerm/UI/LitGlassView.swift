import AppKit

// A raised surface lit by a soft accent glow and a fine bright edge, which clips what sits on it.
final class LitGlassView: NSView, ThemeReapplying {
    enum GlowCorner {
        case topLeft, bottomLeft

        var start: CGPoint { CGPoint(x: 0, y: self == .topLeft ? 1 : 0) }
        var end: CGPoint { CGPoint(x: 0.7, y: self == .topLeft ? 0.1 : 0.9) }
    }

    private let radius: CGFloat
    // The rim interpolates RGB as well as alpha. Light glass fades from its own hue to avoid gray sides.
    private let shadesLightBackground: Bool
    private let glass = CAGradientLayer()
    private let glow = CAGradientLayer()
    private let edge = CAGradientLayer()
    private let edgeShape = CAShapeLayer()

    init(
        radius: CGFloat = ChromeMetrics.Radius.surface, glow corner: GlowCorner = .topLeft,
        translucency: Float = 1, shadesLightBackground: Bool = false
    ) {
        self.radius = radius
        self.shadesLightBackground = shadesLightBackground
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.masksToBounds = true
        glass.opacity = translucency
        glow.type = .radial
        glow.startPoint = corner.start
        glow.endPoint = corner.end
        edgeShape.fillColor = nil
        edgeShape.strokeColor = CGColor(gray: 1, alpha: 1)
        edgeShape.lineWidth = ChromeMetrics.Border.width
        edge.locations = [0.4, 1]
        edge.mask = edgeShape
        for sublayer in [glass, glow, edge] { layer?.addSublayer(sublayer) }
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for sublayer in [glass, glow, edge, edgeShape] { sublayer.frame = bounds }
        let inset = ChromeMetrics.Border.width / 2
        let line = bounds.insetBy(dx: inset, dy: inset)
        edgeShape.path = NSBezierPath(roundedRect: line, xRadius: radius, yRadius: radius).cgPath
        CATransaction.commit()
    }

    func reapplyTheme() {
        let chrome = Theme.current.chrome
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let gradient = ShowcaseGradient(chrome, enabled: shadesLightBackground)
        let light: NSColor
        let clear: NSColor
        if shadesLightBackground && !chrome.background.isDark {
            let (start, end) = gradient.stops(
                chrome.fill(alpha: ChromeTheme.border), chrome.fill(alpha: ChromeTheme.hairline))
            glass.colors = [start.cgColor, end.cgColor]
            light = gradient.highlight(chrome.background.nsColor)
            clear = chrome.tint(chrome.background, alpha: 0)
        } else {
            clear = chrome.fill(alpha: 0)
            glass.colors = [chrome.raised(.modal).cgColor, chrome.raised(.overlay).cgColor]
            light = chrome.background.isDark ? chrome.fill(alpha: ChromeTheme.divider) : chrome.raised(.overlay)
        }
        glow.colors = [
            chrome.tint(chrome.accent, alpha: ChromeTheme.hairline * gradient.contrast).cgColor,
            chrome.tint(chrome.accent, alpha: 0).cgColor,
        ]
        edge.colors = [clear.cgColor, light.cgColor]
        CATransaction.commit()
    }
}
