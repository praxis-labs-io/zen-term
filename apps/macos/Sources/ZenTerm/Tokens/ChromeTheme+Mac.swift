import AppKit
import TerminalKit
import ZenTermCore

// How the Mac paints the core's chrome theme. A tint, a surface, a stacked fill and `standsOffShell` call the core.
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

    func fillAlpha(_ level: FillLevel) -> CGFloat {
        switch level {
        case .rest: return restFillAlpha
        case .hover: return hoverFillAlpha
        case .active: return activeFillAlpha
        }
    }

    func fill(_ level: FillLevel) -> NSColor {
        foreground.nsColor.withAlphaComponent(fillAlpha(level))
    }

    func fill(_ level: FillLevel, over base: FillLevel) -> NSColor {
        let (top, under) = (ColorLayer(foreground, fillAlpha(level)), ColorLayer(foreground, fillAlpha(base)))
        return foreground.nsColor.withAlphaComponent(top.over(base: under).alpha)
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
        role.nsColor.withAlphaComponent(tintAlpha(alpha: alpha))
    }

    // Below `background-alpha` 1 a pane has no fill of its own, so a bare tint would blend with the desktop.
    static func surface(tint: NSColor, over base: NSColor) -> NSColor {
        guard let top = ColorLayer(tint), let under = ColorLayer(base) else { return tint }
        return top.over(base: under).nsColor
    }
}

extension ColorLayer {
    fileprivate init(_ color: Rgb, _ alpha: CGFloat) {
        self.init(red: Double(color.r) / 255, green: Double(color.g) / 255, blue: Double(color.b) / 255, alpha: alpha)
    }

    fileprivate init?(_ color: NSColor) {
        guard let color = color.usingColorSpace(.sRGB) else { return nil }
        self.init(
            red: color.redComponent, green: color.greenComponent, blue: color.blueComponent,
            alpha: color.alphaComponent)
    }

    fileprivate var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
}
