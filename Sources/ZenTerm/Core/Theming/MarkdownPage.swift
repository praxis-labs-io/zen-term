import AppKit
import AppLog
import PageKit
import TerminalKit

// The Markdown renderer a web pane runs, and the theme and tokens it styles a rendered file with.
enum MarkdownPage {
    static let renderer: PageMarkdown? = {
        func read(_ name: String, _ type: String) -> String? {
            guard
                let url = ZenTermResources.bundle.url(
                    forResource: name, withExtension: type, subdirectory: "Resources/markdown")
            else { return nil }
            return try? String(contentsOf: url, encoding: .utf8)
        }
        guard let parser = read("markdown-it.min", "js"), let highlighter = read("prism.min", "js"),
            let renderer = read("markdown", "js"), let stylesheet = read("markdown", "css")
        else {
            Log.warning("the Markdown renderer is missing from the app's resources", category: .surface)
            return nil
        }
        return PageMarkdown(parser: parser, highlighter: highlighter, renderer: renderer, stylesheet: stylesheet)
    }()

    static func theme(_ theme: AppTheme = Theme.current) -> [String: String] {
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
            "--zen-weight-regular": weight(.regular),
            "--zen-weight-medium": weight(.medium),
            "--zen-weight-semibold": weight(.semibold),
            "--zen-radius-control": px(ChromeMetrics.Radius.control),
            "--zen-radius-surface": px(ChromeMetrics.Radius.surface),
            "--zen-border-width": px(ChromeMetrics.Border.width),
        ]
        for (index, color) in terminal.ansi.enumerated() { values["--zen-ansi-\(index)"] = color.hex }
        for role in ChromeType.Role.allCases { values["--zen-size-\(role)"] = px(role.pointSize) }
        let steps: [(Int, CGFloat)] = [
            (2, Spacing.s2), (4, Spacing.s4), (6, Spacing.s6), (8, Spacing.s8), (10, Spacing.s10),
            (12, Spacing.s12), (16, Spacing.s16), (20, Spacing.s20), (24, Spacing.s24), (32, Spacing.s32),
        ]
        for (step, value) in steps { values["--zen-space-\(step)"] = px(value) }
        return values
    }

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
        let alpha = (color.alphaComponent * 1000).rounded() / 1000
        return "rgb(\(channels[0]) \(channels[1]) \(channels[2]) / \(alpha))"
    }

    private static func cssString(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
