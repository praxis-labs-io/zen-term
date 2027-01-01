import AppKit
import TerminalKit
import ZenTermCore

// How the Mac paints the core's chrome theme. Only `standsOffShell` calls the core.
extension ChromeTheme {
    static let tokens = chromeTokens()
    static let whiteGlyph = tokens.whiteGlyph
    static let hairline = CGFloat(tokens.hairline)
    static let border = CGFloat(tokens.border)
    static let restFill = CGFloat(tokens.restFill)
    static let badgeTint = CGFloat(tokens.badgeTint)
    static let flashTint = CGFloat(tokens.flashTint)
    static let paneVeil = CGFloat(tokens.paneVeil)
    static let toastRecession = tokens.toastRecession.map { CGFloat($0) }
    static let primaryHoverBlend = CGFloat(tokens.primaryHoverBlend)
    static let inkBoost = CGFloat(tokens.inkBoost)

    func hue(_ slot: AccentSlot) -> Rgb { hues[slot.ansiIndex] }

    func deepened(_ slot: AccentSlot) -> Rgb { deepenedHues[slot.ansiIndex] }

    func standsOffShell(_ fill: Rgb) -> Bool { ZenTermCore.standsOffShell(fill: fill, frame: frame) }

    func inkAlpha(_ level: InkLevel) -> CGFloat {
        switch level {
        case .faint: return faintInkAlpha
        case .muted: return mutedInkAlpha
        case .subtle: return subtleInkAlpha
        case .normal: return 1
        }
    }

    func ink(_ level: InkLevel) -> NSColor {
        foreground.nsColor.withAlphaComponent(inkAlpha(level))
    }

    var focusRing: NSColor { ink(.muted) }

    func fill(_ level: FillLevel) -> NSColor {
        switch level {
        case .rest: return foreground.nsColor.withAlphaComponent(restFillAlpha)
        case .hover: return foreground.nsColor.withAlphaComponent(hoverFillAlpha)
        case .active: return foreground.nsColor.withAlphaComponent(activeFillAlpha)
        }
    }

    func fill(_ level: FillLevel, over base: FillLevel) -> NSColor {
        let top = fill(level).alphaComponent
        return fill(level).withAlphaComponent(top + fill(base).alphaComponent * (1 - top))
    }

    func structural(_ fill: StructuralFill) -> NSColor {
        switch fill {
        case .settingsGroup: return foreground.nsColor.withAlphaComponent(settingsGroupAlpha)
        case .hairline: return foreground.nsColor.withAlphaComponent(hairlineAlpha)
        case .border: return foreground.nsColor.withAlphaComponent(borderAlpha)
        case .divider: return foreground.nsColor.withAlphaComponent(dividerAlpha)
        case .swatchRing: return foreground.nsColor.withAlphaComponent(swatchRingAlpha)
        }
    }

    func shadow(_ tier: ShadowTier) -> FloatShadow {
        switch tier {
        case .overlay: return overlayShadow
        case .float: return floatShadow
        case .modal: return modalShadow
        }
    }

    func raised(_ tier: ShadowTier) -> NSColor {
        switch tier {
        case .overlay: return overlayRaised.nsColor
        case .float: return floatRaised.nsColor
        case .modal: return modalRaised.nsColor
        }
    }

    // Outside the fill scale because these sit behind text; anything with a sibling fill takes `fill(_:)`, or the pair inverts.
    func tint(_ role: Rgb, alpha: CGFloat) -> NSColor {
        role.nsColor.withAlphaComponent(min(1, alpha * Self.inkBoost))
    }

    // Below `background-alpha` 1 a pane has no fill of its own, so a bare tint would blend with the desktop.
    static func surface(tint: NSColor, over base: NSColor) -> NSColor {
        guard let top = tint.usingColorSpace(.sRGB), let bottom = base.usingColorSpace(.sRGB) else {
            return tint
        }
        let ta = top.alphaComponent
        let ba = bottom.alphaComponent
        let alpha = ta + ba * (1 - ta)
        guard alpha > 0 else { return .clear }
        func channel(_ t: CGFloat, _ b: CGFloat) -> CGFloat { (t * ta + b * ba * (1 - ta)) / alpha }
        return NSColor(
            srgbRed: channel(top.redComponent, bottom.redComponent),
            green: channel(top.greenComponent, bottom.greenComponent),
            blue: channel(top.blueComponent, bottom.blueComponent),
            alpha: alpha)
    }
}
