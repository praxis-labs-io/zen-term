import AppKit
import TerminalKit
import ZenTermCore

// The theme a served page or a rendered Markdown file reads as `--zen-*` variables, and the base stylesheet built on
// them that a page opts into and the Markdown stylesheet extends. The file stylesheet is for a file shown on its own.
enum PageTheme {
    nonisolated static let base: String? = resource("base", "css", in: "page")
    nonisolated static let file: String? = resource("file", "css", in: "page")

    nonisolated static func resource(_ name: String, _ type: String, in folder: String) -> String? {
        guard
            let url = ZenTermResources.bundle.url(
                forResource: name, withExtension: type, subdirectory: "Resources/\(folder)")
        else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    static func variables(_ theme: AppTheme = Theme.current) -> [String: String] {
        let chrome = theme.chrome
        let terminal = theme.terminal
        typealias Spacing = ChromeMetrics.Spacing
        var values: [String: String] = [
            "--zen-color-scheme": chrome.background.isDark ? "dark" : "light",
            "--zen-background": chrome.background.hex,
            "--zen-ink-normal": css(chrome.ink(.normal)),
            "--zen-ink-subtle": css(chrome.ink(.subtle)),
            "--zen-ink-muted": css(chrome.ink(.muted)),
            "--zen-ink-faint": css(chrome.ink(.faint)),
            "--zen-ink-reading": css(chrome.readingInk),
            "--zen-fill-rest": css(chrome.fill(.rest)),
            "--zen-fill-hover": css(chrome.fill(.hover)),
            "--zen-fill-active": css(chrome.fill(.active)),
            "--zen-hairline": css(chrome.fill(alpha: ChromeTheme.hairline)),
            "--zen-border": css(chrome.fill(alpha: ChromeTheme.border)),
            "--zen-divider": css(chrome.fill(alpha: ChromeTheme.divider)),
            "--zen-accent": chrome.accent.hex,
            "--zen-on-accent": chrome.onAccent.hex,
            "--zen-selection": css(chrome.tint(chrome.accent, alpha: ChromeTheme.badgeTint)),
            "--zen-terminal-background": terminal.background.hex,
            "--zen-terminal-foreground": terminal.foreground.hex,
            "--zen-font-text": "-apple-system, system-ui, sans-serif",
            "--zen-font-mono": "\(cssString(terminal.fontName)), ui-monospace, monospace",
            "--zen-size-code": px(terminal.fontSize),
            "--zen-size-reading-heading": px(ChromeType.Reading.heading),
            "--zen-size-reading-subheading": px(ChromeType.Reading.subheading),
            "--zen-size-reading-table": px(ChromeType.Reading.table),
            "--zen-tracking-reading": "\(Double(ChromeType.Reading.tracking))em",
            "--zen-weight-regular": weight(.regular),
            "--zen-weight-medium": weight(.medium),
            "--zen-weight-semibold": weight(.semibold),
            "--zen-radius-inline": px(ChromeMetrics.Radius.inline),
            "--zen-radius-control": px(ChromeMetrics.Radius.control),
            "--zen-radius-surface": px(ChromeMetrics.Radius.surface),
            "--zen-border-width": px(ChromeMetrics.Border.width),
            "--zen-icon-md": px(ChromeMetrics.Icon.md),
            "--zen-reading-column": px(ChromeMetrics.Reading.column),
            "--zen-reading-diagram": px(ChromeMetrics.Reading.diagram),
            "--zen-reading-section-gap": px(ChromeMetrics.Reading.sectionGap),
            "--zen-reading-cell": px(ChromeMetrics.Reading.cell),
        ]
        for (index, color) in terminal.ansi.enumerated() { values["--zen-ansi-\(index)"] = color.hex }
        var linkSurfaces = [chrome.background]
        for (kind, slot) in calloutHues {
            let hue = slot.color(in: terminal)
            let fill = ChromeThemeDeriver.calloutFill(hue, on: chrome.background)
            values["--zen-callout-\(kind)"] = ChromeThemeDeriver.legible(hue, on: [fill]).hex
            values["--zen-callout-\(kind)-fill"] = fill.hex
            linkSurfaces.append(fill)
        }
        values["--zen-link"] = ChromeThemeDeriver.legible(chrome.accent, on: linkSurfaces).hex
        let chipAlpha = Double(cssAlpha(chrome.fill(.rest)))
        let chips = linkSurfaces.map { ChromeThemeDeriver.blend(chrome.foreground, $0, chipAlpha) }
        values["--zen-link-code"] = ChromeThemeDeriver.legible(chrome.accent, on: chips).hex
        for role in ChromeType.Role.allCases { values["--zen-size-\(role)"] = px(role.pointSize) }
        let steps: [(Int, CGFloat)] = [
            (2, Spacing.s2), (4, Spacing.s4), (6, Spacing.s6), (8, Spacing.s8), (10, Spacing.s10),
            (12, Spacing.s12), (16, Spacing.s16), (20, Spacing.s20), (24, Spacing.s24), (32, Spacing.s32),
        ]
        for (step, value) in steps { values["--zen-space-\(step)"] = px(value) }
        return values
    }

    static let calloutHues: [(kind: String, slot: AccentSlot)] = [
        ("note", .blue), ("tip", .green), ("important", .magenta), ("warning", .yellow), ("caution", .red),
    ]

    private static func px(_ points: CGFloat) -> String { "\(Double(points))px" }

    private static func weight(_ weight: ChromeType.Weight) -> String {
        switch weight {
        case .regular: "400"
        case .medium: "500"
        case .semibold: "600"
        }
    }

    private static func css(_ color: NSColor) -> String {
        guard let color = color.usingColorSpace(.sRGB) else { return "transparent" }
        let channels = [color.redComponent, color.greenComponent, color.blueComponent].map { Int(($0 * 255).rounded()) }
        return "rgb(\(channels[0]) \(channels[1]) \(channels[2]) / \(cssAlpha(color)))"
    }

    // The alpha a page is given. A color solved against a fill uses it too, or the page's fill is a shade off the one solved for.
    private static func cssAlpha(_ color: NSColor) -> CGFloat {
        (color.alphaComponent * 1000).rounded() / 1000
    }

    private static func cssString(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
