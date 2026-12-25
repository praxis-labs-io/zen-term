import AppKit

final class SettingsFontPreview: NSView, ThemeReapplying {
    private let sample = "zen-term main ❯ ls -la"

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        clipsToBounds = true
        layer?.cornerRadius = ChromeMetrics.Radius.control
        layer?.masksToBounds = true
        heightAnchor.constraint(equalToConstant: ChromeMetrics.Height.settingsPreview).isActive = true
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(sample)
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func draw(_ dirtyRect: NSRect) {
        let terminal = Theme.current.terminal

        let font = Self.font(for: GeneralConfig.current)
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: terminal.foreground.nsColor,
        ]
        if GeneralConfig.current.fontThicken {
            attributes[.strokeWidth] = -ChromeMetrics.Border.width / 2
        }
        let inset = ChromeMetrics.Spacing.s10
        let lineHeight = font.ascender - font.descender + font.leading
        let line = NSMutableAttributedString(string: sample, attributes: attributes)
        for (token, slot) in [("zen-term", AccentSlot.blue), ("main", .magenta), ("❯", .green)] {
            line.addAttribute(
                .foregroundColor, value: slot.color(in: terminal).nsColor, range: (sample as NSString).range(of: token))
        }
        line.draw(at: NSPoint(x: inset, y: (bounds.height - lineHeight) / 2))
    }

    func reapplyTheme() {
        layer?.backgroundColor = Theme.current.terminal.background.nsColor.cgColor
        needsDisplay = true
    }

    private static func font(for config: GeneralConfig) -> NSFont {
        let size = config.fontSize
        return NSFont(name: config.fontName, size: size) ?? jetBrainsFallback(size: size)
    }

    private static func jetBrainsFallback(size: CGFloat) -> NSFont {
        // swiftlint:disable:next untokened_font - matches Ghostty's embedded fallback family
        return NSFont(name: "JetBrains Mono", size: size) ?? fallbackFont(size: size)
    }

    private static func fallbackFont(size: CGFloat) -> NSFont {
        // swiftlint:disable:next untokened_font - terminal fallback font
        return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }
}
