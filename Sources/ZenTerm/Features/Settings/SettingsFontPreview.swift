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
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: terminal.foreground.nsColor,
        ]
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
        let base = NSFont(name: config.fontName, size: size) ?? fallbackFont(size: size)
        guard config.fontThicken else { return base }
        return NSFontManager.shared.convert(base, toHaveTrait: .boldFontMask)
    }

    private static func fallbackFont(size: CGFloat) -> NSFont {
        // swiftlint:disable:next untokened_font - terminal fallback font
        return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }
}
