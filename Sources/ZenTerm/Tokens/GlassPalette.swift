import TerminalKit
import simd

// The colors of a showcase glass card. Mirrors Palette in glass.metal, where each alpha is the most that part shows.
struct GlassPalette {
    var edge: SIMD4<Float>
    var streak: SIMD4<Float>
    var core: SIMD4<Float>
    var unlit: SIMD4<Float>
    var lit: SIMD4<Float>
    var middle: SIMD4<Float>
    var dim: SIMD4<Float>
    var pool: SIMD4<Float>
    var wash: SIMD4<Float>
    var halo: SIMD4<Float>
    var shadow: SIMD4<Float>
    // How far the shadow falls below a card, then how far it spreads.
    var cast: SIMD2<Float>
    var glowEdge: Float

    init(_ chrome: ChromeTheme) {
        self = chrome.background.isDark ? Self(dark: chrome) : Self(light: chrome)
    }

    private init(dark chrome: ChromeTheme) {
        let white = ChromeThemeDeriver.whiteGlyph
        let (ground, ink, accent) = (chrome.background, chrome.foreground, chrome.accent)
        let light = ChromeThemeDeriver.blend(ink, accent, 0.08)
        edge = Self.part(ChromeThemeDeriver.blend(ground, ChromeThemeDeriver.blend(accent, ink, 0.35), 0.12), 0.06)
        streak = Self.part(light, 0.34)
        core = Self.part(ChromeThemeDeriver.blend(accent, white, 0.23), 0.24)
        unlit = Self.part(ChromeThemeDeriver.blend(ground, ink, 0.12), 0.055)
        lit = Self.part(ChromeThemeDeriver.blend(ink, accent, 0.35), 0.09)
        middle = Self.part(ChromeThemeDeriver.blend(ChromeThemeDeriver.blend(accent, ink, 0.3), ground, 0.38), 0.05)
        dim = Self.part(ChromeThemeDeriver.blend(ink, ground, 0.05), 0.12)
        pool = Self.part(light, 0.07)
        wash = Self.part(ground, 0.2)
        halo = Self.part(accent, 0.1)
        shadow = Self.part(TerminalColor(red: 0, green: 0, blue: 0), 0.26)
        cast = [0, 20]
        glowEdge = 0.05
    }

    private init(light chrome: ChromeTheme) {
        let white = ChromeThemeDeriver.whiteGlyph
        let (ground, ink, accent) = (chrome.background, chrome.foreground, chrome.accent)
        edge = Self.part(ink, 0.12)
        streak = Self.part(accent, 0.55)
        core = Self.part(accent, 0.4)
        unlit = Self.part(white, 0.45)
        lit = Self.part(ChromeThemeDeriver.blend(accent, white, 0.2), 0.6)
        middle = Self.part(white, 0.3)
        dim = Self.part(ChromeThemeDeriver.blend(ink, ground, 0.05), 0.3)
        pool = Self.part(accent, 0.14)
        wash = Self.part(ground, 0.3)
        halo = Self.part(accent, 0.1)
        shadow = Self.part(ink, 0.12)
        cast = [6, 18]
        glowEdge = 0.05
    }

    private static func part(_ color: TerminalColor, _ alpha: Float) -> SIMD4<Float> {
        [Float(color.red) / 255, Float(color.green) / 255, Float(color.blue) / 255, alpha]
    }
}
