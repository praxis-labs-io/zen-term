import AppKit
import ZenTermCore

// A raised surface lit by a soft accent glow and a fine bright edge, which clips what sits on it.
final class LitGlassView: NSView, ThemeReapplying {
    enum GlowCorner {
        case topLeft, bottomLeft

        var start: CGPoint { CGPoint(x: 0, y: self == .topLeft ? 1 : 0) }
        var end: CGPoint { CGPoint(x: 0.7, y: self == .topLeft ? 0.1 : 0.9) }
    }

    enum Lighting {
        case corner(GlowCorner)
        // One light over several pieces of glass, placed by whoever owns it (`placeLight`).
        case shared(LitGlassLight.Reach)
    }

    private let radius: CGFloat
    private let glass = CAGradientLayer()
    private let edge = CAGradientLayer()
    private let edgeShape = CAShapeLayer()
    private let rim = CALayer()
    private let glow = CAGradientLayer()
    private let light: LitGlassLight?

    init(radius: CGFloat = ChromeMetrics.Radius.surface, lighting: Lighting = .corner(.topLeft)) {
        self.radius = radius
        if case .shared(let reach) = lighting { light = LitGlassLight(reach) } else { light = nil }
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.masksToBounds = true
        edgeShape.fillColor = nil
        edgeShape.strokeColor = CGColor(gray: 1, alpha: 1)
        edgeShape.lineWidth = ChromeMetrics.Border.width
        layer?.addSublayer(glass)
        if case .corner(let corner) = lighting {
            glow.type = .radial
            glow.startPoint = corner.start
            glow.endPoint = corner.end
            edge.locations = [0.4, 1]
            layer?.addSublayer(glow)
        }
        if let light { layer?.addSublayer(light.pool) }
        rim.addSublayer(edge)
        if let light { rim.addSublayer(light.shine) }
        rim.mask = edgeShape
        layer?.addSublayer(rim)
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for sublayer in [glass, glow, rim, edge, edgeShape] { sublayer.frame = bounds }
        let inset = ChromeMetrics.Border.width / 2
        let line = bounds.insetBy(dx: inset, dy: inset)
        edgeShape.path = NSBezierPath(roundedRect: line, xRadius: radius, yRadius: radius).cgPath
        if light != nil { slantFromTopRight() }
        CATransaction.commit()
    }

    // In this view's own coordinates.
    func placeLight(at point: CGPoint) { light?.place(at: point) }

    private func slantFromTopRight() {
        guard !bounds.isEmpty else { return }
        let (across, up) = (LitGlassLight.slant.dx, LitGlassLight.slant.dy)
        let reach = (bounds.width * across + bounds.height * up) / 2
        let run = CGVector(dx: across * reach / bounds.width, dy: up * reach / bounds.height)
        for gradient in [glass, edge] {
            gradient.startPoint = CGPoint(x: 0.5 + run.dx, y: 0.5 + run.dy)
            gradient.endPoint = CGPoint(x: 0.5 - run.dx, y: 0.5 - run.dy)
        }
    }

    func reapplyTheme() {
        let chrome = Theme.current.chrome
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if let light {
            let palette = LitGlassPalette(chrome, isTile: light.reach == .tile)
            layer?.backgroundColor = palette.fill.cgColor
            glass.colors = palette.sheen.map(\.cgColor)
            edge.colors = palette.edge.map(\.cgColor)
            light.tint(palette)
            return
        }
        glass.colors = [chrome.raised(.modal).cgColor, chrome.raised(.overlay).cgColor]
        glow.colors = [
            chrome.tint(chrome.accent, alpha: ChromeTheme.hairline).cgColor,
            chrome.tint(chrome.accent, alpha: 0).cgColor,
        ]
        let light = chrome.isDark ? chrome.structural(.divider) : chrome.raised(.overlay)
        edge.colors = [chrome.tint(chrome.foreground, alpha: 0).cgColor, light.cgColor]
    }
}
