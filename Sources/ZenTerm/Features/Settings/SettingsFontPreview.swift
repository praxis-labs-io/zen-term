import AppKit

final class SettingsFontPreview: NSView, ThemeReapplying {
    private let sample = "$ echo \"Hello, ZenTerm\""

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        heightAnchor.constraint(equalToConstant: ChromeMetrics.Height.settingsPreview).isActive = true
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(sample)
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func draw(_ dirtyRect: NSRect) {
        let terminal = Theme.current.terminal
        terminal.background.nsColor.setFill()
        dirtyRect.fill()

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
        (sample as NSString).draw(
            at: NSPoint(x: inset, y: max(inset, (bounds.height - lineHeight) / 2)), withAttributes: attributes)
    }

    func reapplyTheme() {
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
