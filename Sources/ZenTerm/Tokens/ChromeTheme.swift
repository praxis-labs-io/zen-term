import AppKit
import TerminalKit

struct ChromeTheme: Equatable {
    let background: TerminalColor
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
    let overlayShadowAlpha: CGFloat
    let floatShadowAlpha: CGFloat
    let modalShadowAlpha: CGFloat
    let overlayRaised: TerminalColor
    let floatRaised: TerminalColor
    let modalRaised: TerminalColor
    let chipRaised: TerminalColor
    // Every ANSI slot by its index, deepened for a line-solid chip's tile (`ChromeThemeDeriver.deepened`).
    let deepenedHues: [TerminalColor]
    let deepenedWarning: TerminalColor
    // Every ANSI slot by its index, lifted for a line-graphite chip's icon (`ChromeThemeDeriver.lifted`).
    let liftedHues: [TerminalColor]
    let liftedWarning: TerminalColor
    // Lifts fills and tints only; above `1 / inkBoost` a level clamps to opaque.
    static let inkBoost: CGFloat = 1.15

    enum InkLevel: CaseIterable {
        case faint
        case muted
        case subtle
        case normal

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

    func lifted(_ slot: AccentSlot) -> TerminalColor {
        liftedHues[slot.ansiIndex]
    }

    func ink(_ level: InkLevel) -> NSColor {
        foreground.nsColor.withAlphaComponent(level.alpha)
    }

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
        fill(alpha: level.alpha)
    }

    func fill(_ level: FillLevel, over base: FillLevel) -> NSColor {
        let top = fill(level).alphaComponent
        return fill(level).withAlphaComponent(top + fill(base).alphaComponent * (1 - top))
    }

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
