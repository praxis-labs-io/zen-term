import AppKit
import TerminalKit

// A process's chip: a small app icon in its brand's colors, or the theme's in the chip style the config names.
final class IconBadge: NSView, ThemeReapplying {
    enum Size {
        case small
        case regular

        var side: CGFloat {
            switch self {
            case .small: return 16
            case .regular: return 28
            }
        }

        var imageSide: CGFloat {
            switch self {
            case .small: return 11
            case .regular: return 16
            }
        }
    }

    private struct Paint {
        let fill: NSColor
        let glyph: NSColor?
        var alpha: CGFloat = 1
    }

    private let icon = NSImageView()
    private let size: Size
    private(set) var process: ProcessIcon
    private let sheen = NSView()
    private let sheenLayer = CAGradientLayer()
    private lazy var iconWidth = icon.widthAnchor.constraint(equalToConstant: size.imageSide)
    private lazy var iconHeight = icon.heightAnchor.constraint(equalToConstant: size.imageSide)

    init(process: ProcessIcon, size: Size) {
        self.size = size
        self.process = process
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
        let paint = Self.paint(process, style: GeneralConfig.current.chipStyle)
        icon.contentTintColor = paint.glyph
        alphaValue = paint.alpha
        layer?.backgroundColor = paint.fill.cgColor
        layer?.borderColor = Theme.current.chrome.fill(alpha: ChromeTheme.border).cgColor
        layer?.borderWidth = ChromeMetrics.Border.width
        sheenLayer.colors = ChipSheen.colors(.chip)
    }

    private static func paint(_ process: ProcessIcon, style: GeneralConfig.ChipStyle) -> Paint {
        let look = process.look
        let chrome = Theme.current.chrome
        let raised = chrome.chipRaised.nsColor
        switch look {
        case .brand(let fill, let glyph):
            return Paint(fill: fill.nsColor, glyph: glyph.nsColor)
        case .artwork(let fill):
            return Paint(fill: fill.nsColor, glyph: nil)
        case .catalog:
            return Paint(fill: raised, glyph: chrome.ink(.normal))
        case .neutral, .muted, .faint, .purpose, .accent, .warning:
            break
        }
        let alpha = look == .faint ? ChromeTheme.InkLevel.faint.alpha : 1
        let white = ChromeThemeDeriver.whiteGlyph.nsColor
        let hue: TerminalColor? =
            switch look {
            case .warning: chrome.warning
            case .purpose, .accent:
                look.hue(beside: chrome.accentSlot).map { $0.color(in: Theme.current.terminal) }
            default: nil
            }
        switch style {
        case .lineGraphite:
            // swiftlint:disable:next raw_alpha - graphite is one tile on every theme, so its glyph alpha is too
            let icon = white.withAlphaComponent(ChromeThemeDeriver.graphiteGlyph)
            let glyph: NSColor =
                switch look {
                case .warning: chrome.liftedWarning.nsColor
                case .accent: look.hue(beside: chrome.accentSlot).map { chrome.lifted($0).nsColor } ?? icon
                // swiftlint:disable:next raw_alpha - graphite is one tile on every theme, so its muted alpha is too
                case .muted: white.withAlphaComponent(ChromeThemeDeriver.graphiteMutedGlyph)
                default: icon
                }
            return Paint(fill: ChromeThemeDeriver.graphiteChip.nsColor, glyph: glyph, alpha: alpha)
        case .lineSolid:
            let tile =
                look == .warning
                ? chrome.deepenedWarning : process.solidHue(beside: chrome.accentSlot).map(chrome.deepened)
            if let tile { return Paint(fill: tile.nsColor, glyph: white, alpha: alpha) }
        case .line:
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
