import AppKit
import TerminalKit

// A process's chip: a small app icon in its brand's colors, or the theme's in its icon style.
final class IconBadge: NSView, ThemeReapplying {
    enum Size {
        case small
        case regular
        case large

        var side: CGFloat {
            switch self {
            case .small: return 16
            case .regular: return 28
            case .large: return ChromeMetrics.Height.xl
            }
        }

        var imageSide: CGFloat {
            switch self {
            case .small: return 10
            case .regular: return 16
            case .large: return ChromeMetrics.Height.control
            }
        }
    }

    private struct Paint {
        let fill: NSColor
        let glyph: NSColor?
        var alpha: CGFloat = 1
        // A fill that stands off the window shell by itself. A light theme's dark edge muddies it.
        var standsAlone = false
    }

    private let icon = NSImageView()
    private let size: Size
    private(set) var process: ProcessIcon
    // Nil follows the configured style; a picker previewing each style sets its own.
    var style: GeneralConfig.IconStyle?
    private let sheen = NSView()
    private let sheenLayer = CAGradientLayer()
    private lazy var iconWidth = icon.widthAnchor.constraint(equalToConstant: size.imageSide)
    private lazy var iconHeight = icon.heightAnchor.constraint(equalToConstant: size.imageSide)

    init(process: ProcessIcon, size: Size, style: GeneralConfig.IconStyle? = nil) {
        self.size = size
        self.process = process
        self.style = style
        super.init(frame: NSRect(x: 0, y: 0, width: size.side, height: size.side))
        wantsLayer = true
        layer?.cornerRadius = ChromeMetrics.Radius.icon(size.side)
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        translatesAutoresizingMaskIntoConstraints = false
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.imageScaling = .scaleProportionallyUpOrDown
        addSubview(icon)
        ChipSheen.shape(sheenLayer, .chip)
        sheen.layer = sheenLayer
        sheen.wantsLayer = true
        sheen.frame = bounds
        sheen.autoresizingMask = [.width, .height]
        addSubview(sheen)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size.side),
            heightAnchor.constraint(equalToConstant: size.side),
            icon.centerXAnchor.constraint(equalTo: centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        present(process)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(_ process: ProcessIcon, animated: Bool = true) {
        guard process != self.process else { return }
        if animated, window != nil, let layer { Motion.crossfade(layer) }
        present(process)
    }

    private func present(_ process: ProcessIcon) {
        self.process = process
        icon.image = process.image
        icon.setAccessibilityLabel(process.name)
        iconWidth.constant = size.imageSide * process.scale
        iconHeight.constant = size.imageSide * process.scale
        NSLayoutConstraint.activate([iconWidth, iconHeight])
        reapplyTheme()
    }

    func reapplyTheme() {
        let paint = Self.paint(process, style: style ?? GeneralConfig.current.iconStyle)
        icon.contentTintColor = paint.glyph
        alphaValue = paint.alpha
        layer?.backgroundColor = paint.fill.cgColor
        let chrome = Theme.current.chrome
        let isEdged = chrome.background.isDark || !paint.standsAlone
        layer?.borderColor = chrome.fill(alpha: ChromeTheme.border).cgColor
        layer?.borderWidth = isEdged ? ChromeMetrics.Border.width : 0
        let lightFoot = isEdged ? ChipSheen.lightPaleChipFoot : ChipSheen.lightHueChipFoot
        sheenLayer.colors = ChipSheen.colors(
            .chip, chipFoot: chrome.background.isDark ? ChipSheen.chipFoot : lightFoot)
    }

    private static func paint(_ process: ProcessIcon, style: GeneralConfig.IconStyle) -> Paint {
        let look = process.look
        let chrome = Theme.current.chrome
        let raised = chrome.chipRaised.nsColor
        switch look {
        case .brand(let fill, let glyph):
            return Paint(fill: fill.nsColor, glyph: glyph.nsColor, standsAlone: chrome.standsOffShell(fill))
        case .artwork(let fill):
            return Paint(fill: fill.nsColor, glyph: nil, standsAlone: chrome.standsOffShell(fill))
        case .favicon:
            return Paint(fill: raised, glyph: nil)
        case .catalog:
            return Paint(fill: raised, glyph: chrome.ink(.normal))
        case .neutral, .muted, .faint, .purpose, .accent, .warning:
            break
        }
        let alpha = look == .faint ? chrome.inkAlpha(.faint) : 1
        let white = ChromeThemeDeriver.whiteGlyph.nsColor
        let hue: TerminalColor? =
            switch look {
            case .warning: chrome.warning
            case .purpose, .accent:
                look.hue(beside: chrome.accentSlot).map { $0.color(in: Theme.current.terminal) }
            default: nil
            }
        switch style {
        case .neutral:
            let glyph = look == .warning || look == .accent ? hue?.nsColor : nil
            return Paint(fill: raised, glyph: glyph ?? chrome.ink(look == .muted ? .muted : .normal), alpha: alpha)
        case .solid:
            let tile =
                look == .warning
                ? chrome.deepenedWarning : process.solidHue(beside: chrome.accentSlot).map(chrome.deepened)
            if let tile {
                return Paint(fill: tile.nsColor, glyph: white, alpha: alpha, standsAlone: chrome.standsOffShell(tile))
            }
        case .tinted:
            break
        }
        if let hue {
            return Paint(
                fill: ChromeTheme.surface(tint: chrome.tint(hue, alpha: ChromeTheme.badgeTint), over: raised),
                glyph: hue.nsColor, alpha: alpha)
        }
        return Paint(fill: raised, glyph: chrome.ink(look == .muted ? .muted : .normal), alpha: alpha)
    }

    var fillForTesting: CGColor? { layer?.backgroundColor }
    var iconImageForTesting: NSImage? { icon.image }
    var iconTintForTesting: NSColor? { icon.contentTintColor }
}
