import AppKit
import ZenTermCore

// Keep the midpoint of broad surfaces. Highlights and glows still fall away to transparent.
struct ShowcaseGradient {
    let contrast: CGFloat

    init(_ chrome: ChromeTheme, enabled: Bool = true) {
        contrast = enabled && !chrome.isDark ? 0.78 : 1
    }

    func highlight(_ color: NSColor) -> NSColor {
        contrast == 1 ? color : color.withAlphaComponent(contrast)
    }

    func stops(_ start: NSColor, _ end: NSColor) -> (NSColor, NSColor) {
        guard contrast < 1 else { return (start, end) }
        let inset = (1 - contrast) / 2
        return (
            start.blended(withFraction: inset, of: end) ?? start,
            end.blended(withFraction: inset, of: start) ?? end
        )
    }
}
