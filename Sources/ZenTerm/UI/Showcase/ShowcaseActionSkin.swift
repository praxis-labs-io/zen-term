import AppKit

struct ShowcaseActionSkin {
    typealias Size = ChromeMetrics.ShowcaseAction
    private typealias Space = ChromeMetrics.Spacing

    enum State {
        case rest, hover, press

        var lift: CGFloat {
            switch self {
            case .rest: 0
            case .hover: Size.lift
            case .press: -Size.travel
            }
        }

        var glowBlur: CGFloat {
            switch self {
            case .rest: Size.restBlur
            case .hover: Size.hoverBlur
            case .press: Size.pressBlur
            }
        }
    }

    let size: Size
    let state: State
    let softensLightGradient: Bool
    let chrome = Theme.current.chrome

    func base(in bounds: NSRect) {
        let face = bounds.insetBy(dx: Size.glowReach, dy: Size.glowReach)
        let path = NSBezierPath(roundedRect: face, xRadius: size.radius, yRadius: size.radius)
        let glow = chrome.tint(chrome.accent, alpha: state == .rest ? ChromeTheme.hairline : ChromeTheme.border)
        shadow(path, color: glow, blur: state.glowBlur, drop: state == .press ? Size.depth : Space.s10)
        let ground = chrome.background.isDark ? chrome.background.nsColor : FloatShadow.color(.overlay)
        shadow(path, color: ground, blur: state == .hover ? Space.s12 : Space.s10, drop: Space.s6)
        path.transform(using: AffineTransform(translationByX: 0, byY: -Size.depth))
        surface(chrome.tint(chrome.accent, alpha: ChromeTheme.FillLevel.rest.alpha)).setFill()
        path.fill()
    }

    private func shadow(_ path: NSBezierPath, color: NSColor, blur: CGFloat, drop: CGFloat) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -drop), blur: blur, color: color.cgColor)
        chrome.background.nsColor.setFill()
        path.fill()
        context.restoreGState()
    }

    private func surface(_ tint: NSColor) -> NSColor {
        ChromeTheme.surface(tint: tint, over: chrome.background.nsColor)
    }

    func face(in bounds: NSRect, label: NSAttributedString) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: size.radius, yRadius: size.radius)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        path.addClip()
        let light = surface(chrome.fill(state == .hover ? .hover : .rest))
        let gradient = ShowcaseGradient(chrome, enabled: softensLightGradient)
        let (start, end) = gradient.stops(light, chrome.background.nsColor)
        NSGradient(starting: start, ending: end)?.draw(in: bounds, angle: -75)
        let tint = chrome.tint(chrome.accent, alpha: ChromeTheme.border * gradient.contrast)
        NSGradient(starting: tint, ending: chrome.tint(chrome.accent, alpha: 0))?.draw(
            in: bounds, relativeCenterPosition: NSPoint(x: 0.04, y: 0.1))
        let shade = gradient.highlight(chrome.background.nsColor)
        let lowerEdge = NSRect(x: 0, y: 0, width: bounds.width, height: Space.s6)
        NSGradient(starting: shade, ending: chrome.tint(chrome.background, alpha: 0))?.draw(in: lowerEdge, angle: 90)
        path.lineWidth = ChromeMetrics.Border.width * 2
        chrome.tint(chrome.accent, alpha: ChromeTheme.badgeTint).setStroke()
        path.stroke()
        let below = bounds.offsetBy(dx: 0, dy: -ChromeMetrics.Border.width)
        path.append(NSBezierPath(roundedRect: below, xRadius: size.radius, yRadius: size.radius))
        path.windingRule = .evenOdd
        chrome.fill(alpha: ChromeTheme.divider).setFill()
        path.fill()
        let text = label.size()
        label.draw(at: NSPoint(x: bounds.midX - text.width / 2, y: bounds.midY - text.height / 2))
    }
}
