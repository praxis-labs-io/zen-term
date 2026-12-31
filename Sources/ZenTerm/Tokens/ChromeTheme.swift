import AppKit
import TerminalKit
import ZenTermCore

struct ChromeTheme: Equatable {
    let background: TerminalColor
    // The window shell behind the panes. A dark theme's is its background, lifted by the blur behind the window.
    let frame: TerminalColor
    let foreground: TerminalColor
    let info: TerminalColor
    let warning: TerminalColor
    let destructive: TerminalColor
    let accent: TerminalColor
    let accentSlot: AccentSlot
    let onAccent: TerminalColor
    let working: TerminalColor
    let done: TerminalColor
    let blocked: TerminalColor
    let positive: TerminalColor
    let cursor: TerminalColor
    /// Per theme: foreground to background separation runs 0.40 to 0.94, so a constant alpha is not a constant border.
    let fillScale: CGFloat
    // Dark ink over a light window reads heavier than light ink over a dark one at the same alpha.
    let stateFillScale: CGFloat
    let overlayShadowAlpha: CGFloat
    let floatShadowAlpha: CGFloat
    let modalShadowAlpha: CGFloat
    let overlayRaised: TerminalColor
    let floatRaised: TerminalColor
    let modalRaised: TerminalColor
    let chipRaised: TerminalColor
    // Every ANSI slot by its index, deepened for a solid chip's tile (`ChromeThemeDeriver.deepened`).
    let deepenedHues: [TerminalColor]
    let deepenedWarning: TerminalColor
    // Per theme: dark ink on a light window holds less contrast than light ink on a dark one at the same alpha.
    let faintInkAlpha: CGFloat
    let mutedInkAlpha: CGFloat
    let subtleInkAlpha: CGFloat
    // Lifts fills and tints only; above `1 / inkBoost` a level clamps to opaque.
    static let inkBoost: CGFloat = 1.15

    enum InkLevel: CaseIterable {
        case faint
        case muted
        case subtle
        case normal

        // A dark theme's strength, and the least a light theme takes (`ChromeTheme.inkAlpha(_:)`).
        var alpha: CGFloat {
            switch self {
            case .faint: return 0.41
            case .muted: return 0.53
            case .subtle: return 0.725
            case .normal: return 1
            }
        }
    }

    func deepened(_ slot: AccentSlot) -> TerminalColor {
        deepenedHues[slot.ansiIndex]
    }

    // WCAG contrast with the window shell past which a fill reads as a shape with no edge drawn.
    static let unedgedContrast = 1.5

    func standsOffShell(_ fill: TerminalColor) -> Bool {
        ChromeThemeDeriver.contrastRatio(fill, frame) >= Self.unedgedContrast
    }

    func inkAlpha(_ level: InkLevel) -> CGFloat {
        switch level {
        case .faint: return faintInkAlpha
        case .muted: return mutedInkAlpha
        case .subtle: return subtleInkAlpha
        case .normal: return level.alpha
        }
    }

    func ink(_ level: InkLevel) -> NSColor {
        foreground.nsColor.withAlphaComponent(inkAlpha(level))
    }

    // Outside `InkLevel` because only a Markdown page's paragraphs take it, a step under their headings and bold text.
    var readingInk: NSColor { foreground.nsColor.withAlphaComponent(0.85) }

    var focusRing: NSColor { ink(.muted) }

    enum FillLevel: CaseIterable {
        case rest
        case hover
        case active

        var alpha: CGFloat {
            switch self {
            case .rest: return 0.06
            case .hover: return 0.09
            case .active: return 0.12
            }
        }
    }

    func fill(_ level: FillLevel) -> NSColor {
        fill(alpha: level.alpha * stateFillScale)
    }

    func fill(_ level: FillLevel, over base: FillLevel) -> NSColor {
        let top = fill(level).alphaComponent
        return fill(level).withAlphaComponent(top + fill(base).alphaComponent * (1 - top))
    }

    static let settingsGroup: CGFloat = 0.035
    static let hairline: CGFloat = 0.08
    static let border: CGFloat = 0.10
    static let divider: CGFloat = 0.15
    /// Heavier than `border`: it has to contain an arbitrary color, and a black slot vanishes on the list card.
    static let swatchRing: CGFloat = 0.15

    func fill(alpha: CGFloat) -> NSColor {
        foreground.nsColor.withAlphaComponent(min(1, alpha * Self.inkBoost * fillScale))
    }

    func shadowAlpha(_ tier: FloatShadow.Tier) -> CGFloat {
        switch tier {
        case .overlay: return overlayShadowAlpha
        case .float: return floatShadowAlpha
        case .modal: return modalShadowAlpha
        }
    }

    func raised(_ tier: FloatShadow.Tier) -> NSColor {
        switch tier {
        case .overlay: return overlayRaised.nsColor
        case .float: return floatRaised.nsColor
        case .modal: return modalRaised.nsColor
        }
    }

    static let badgeTint: CGFloat = 0.15
    static let calloutTint: CGFloat = 0.10
    static let flashTint: CGFloat = 0.5
    // A layer opacity, not a fill: the pane's own background laid over it while a float is up.
    static let paneVeil: CGFloat = 0.5
    // The window background laid over each folded toast behind the front one, deepest last.
    static let toastRecession: [CGFloat] = [0.25, 0.55]
    // Above the hover level: blended into an opaque accent, that level steps half as far as a neutral hover.
    static let primaryHoverBlend: CGFloat = 0.20

    /// Outside `fillScale` because these sit behind text; anything with a sibling fill takes `fill(_:)`, or the pair inverts.
    func tint(_ role: TerminalColor, alpha: CGFloat) -> NSColor {
        role.nsColor.withAlphaComponent(min(1, alpha * Self.inkBoost))
    }

    /// Below `background-alpha` 1 a pane has no fill of its own, so a bare tint would blend with the desktop.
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
