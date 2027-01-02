import AppKit
import TerminalKit
import ZenTermCore

// The colors of glass under a light that moves. Each alpha is the most that part shows.
struct LitGlassPalette {
    let fill: NSColor
    // From the top right corner to the bottom left one.
    let sheen: [NSColor]
    let edge: [NSColor]
    let pool: NSColor
    let shine: NSColor
    let core: NSColor

    init(_ chrome: ChromeTheme, isTile: Bool) {
        self = chrome.isDark ? Self(dark: chrome, isTile: isTile) : Self(light: chrome, isTile: isTile)
    }

    private init(
        fill: Rgb, sheen: [(Rgb, CGFloat)], edge: Rgb, edgeAlphas: [CGFloat],
        pool: (Rgb, CGFloat), shine: (Rgb, CGFloat), core: (Rgb, CGFloat)
    ) {
        func part(_ part: (Rgb, CGFloat)) -> NSColor { part.0.nsColor.withAlphaComponent(part.1) }
        self.fill = fill.nsColor
        self.sheen = sheen.map(part)
        self.edge = edgeAlphas.map { part((edge, $0)) }
        self.pool = part(pool)
        self.shine = part(shine)
        self.core = part(core)
    }

    private init(dark chrome: ChromeTheme, isTile: Bool) {
        let (ground, ink, accent) = (chrome.background, chrome.foreground, chrome.accent)
        let haze = blend(a: blend(a: ink, b: accent, t: 0.4), b: ground, t: 0.4)
        let light = isTile ? 0.45 : 0.3
        self.init(
            fill: isTile ? ground : blend(a: ink, b: ground, t: 0.02),
            sheen: isTile
                ? [(accent, 0.14), (haze, 0.1), (ground, 0.12)] : [(accent, 0.07), (haze, 0.07), (ground, 0.1)],
            edge: blend(a: ink, b: accent, t: 0.6), edgeAlphas: [0.2, 0.08],
            pool: (accent, 0.1 * light), shine: (accent, 0.6 * light),
            core: (blend(a: ink, b: accent, t: 0.7), 0.85 * light))
    }

    private init(light chrome: ChromeTheme, isTile: Bool) {
        let (ground, ink, accent) = (chrome.background, chrome.foreground, chrome.accent)
        let white = ChromeTheme.whiteGlyph
        self.init(
            fill: blend(a: white, b: ground, t: isTile ? 0.8 : 0.55),
            sheen: [(accent, isTile ? 0.12 : 0.06), (white, 0.3), (ground, 0.3)],
            edge: ink, edgeAlphas: [0.1, 0.16],
            pool: (accent, isTile ? 0.12 : 0.08), shine: (accent, 0.5), core: (accent, 0.45))
    }
}
