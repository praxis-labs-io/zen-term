import AppKit
import TerminalKit

enum FloatShadow {
    enum Tier: CaseIterable {
        case overlay
        case float
        case modal

        var darkening: CGFloat {
            switch self {
            case .overlay: return 7
            case .float: return 12
            case .modal: return 18
            }
        }

        // The tier most often stacked on another float lifts most.
        var lightening: CGFloat {
            switch self {
            case .overlay: return 7
            case .float: return 5
            case .modal: return 3
            }
        }

        /// Dark themes cannot show the target darkening without a heavy halo; the 1pt edge carries their depth.
        var maxAlpha: CGFloat {
            switch self {
            case .overlay: return 0.18
            case .float: return 0.30
            case .modal: return 0.38
            }
        }

        var blur: CGFloat {
            switch self {
            case .overlay: return 4
            case .float: return 8
            case .modal: return 12
            }
        }

        var offset: NSSize {
            switch self {
            case .overlay: return NSSize(width: 0, height: -2)
            case .float: return NSSize(width: 0, height: -3)
            case .modal: return NSSize(width: 0, height: -4)
            }
        }

        // A blur radius describes the falloff, not the full extent of the painted shadow.
        var reach: CGFloat { 3 * blur }

        // A light window shows a shadow whole, so a light theme takes the shape macOS casts: wide, soft and falling well below.
        var lightDarkening: CGFloat {
            switch self {
            case .overlay: return 11
            case .float: return 13
            case .modal: return 17.5
            }
        }

        var lightBlur: CGFloat {
            switch self {
            case .overlay: return 10
            case .float: return 20
            case .modal: return 30
            }
        }

        var lightOffset: NSSize {
            switch self {
            case .overlay: return NSSize(width: 0, height: -4)
            case .float: return NSSize(width: 0, height: -8)
            case .modal: return NSSize(width: 0, height: -12)
            }
        }

    }

    /// `CGContext` blur renders at half the `NSShadow` scale.
    static let contextBlurScale: CGFloat = 2

    static func cast(_ tier: Tier, on background: TerminalColor) -> (blur: CGFloat, offset: NSSize) {
        background.isDark ? (tier.blur, tier.offset) : (tier.lightBlur, tier.lightOffset)
    }

    /// The room around a card that its shadow is drawn into on `background`.
    static func room(_ tier: Tier, on background: TerminalColor) -> CGFloat {
        background.isDark ? tier.reach : tier.lightBlur * contextBlurScale - tier.lightOffset.height
    }

    static var edge: NSColor { Theme.current.chrome.fill(alpha: ChromeTheme.hairline) }

    /// Black is theme-independent; its strength is solved per theme.
    static func color(_ tier: Tier) -> NSColor {
        NSColor.black.withAlphaComponent(Theme.current.chrome.shadowAlpha(tier))
    }

    /// Set via `NSView.shadow`: subtree insertion zeroes `layer.shadow*`.
    static func apply(_ tier: Tier, to view: NSView) {
        view.layer?.masksToBounds = false
        let shadow = NSShadow()
        shadow.shadowColor = color(tier)
        let cast = cast(tier, on: Theme.current.chrome.background)
        shadow.shadowBlurRadius = cast.blur
        shadow.shadowOffset = cast.offset
        view.shadow = shadow
    }
}
