import TerminalKit
import ZenTermCore
import simd

// Mirrors Palette in glass.metal. Each alpha is the most that part of a card shows.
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
        self = chrome.isDark ? Self(dark: chrome) : Self(light: chrome)
    }

    private init(dark chrome: ChromeTheme) {
        let white = ChromeTheme.whiteGlyph
        let (ground, ink, accent) = (chrome.background, chrome.foreground, chrome.accent)
        let light = blend(a: ink, b: accent, t: 0.08)
        edge = Self.part(blend(a: ground, b: blend(a: accent, b: ink, t: 0.35), t: 0.12), 0.06)
        streak = Self.part(light, 0.34)
        core = Self.part(blend(a: accent, b: white, t: 0.23), 0.24)
        unlit = Self.part(blend(a: ground, b: ink, t: 0.12), 0.055)
        lit = Self.part(blend(a: ink, b: accent, t: 0.35), 0.09)
        middle = Self.part(blend(a: blend(a: accent, b: ink, t: 0.3), b: ground, t: 0.38), 0.05)
        dim = Self.part(blend(a: ink, b: ground, t: 0.05), 0.12)
        pool = Self.part(light, 0.07)
        wash = Self.part(ground, 0.2)
        halo = Self.part(accent, 0.1)
        shadow = Self.part(Rgb(r: 0, g: 0, b: 0), 0.26)
        cast = [0, 20]
        glowEdge = 0.05
    }

    private init(light chrome: ChromeTheme) {
        let white = ChromeTheme.whiteGlyph
        let (ground, ink, accent) = (chrome.background, chrome.foreground, chrome.accent)
        edge = Self.part(ink, 0.12)
        streak = Self.part(accent, 0.55)
        core = Self.part(accent, 0.4)
        unlit = Self.part(white, 0.45)
        lit = Self.part(blend(a: accent, b: white, t: 0.2), 0.6)
        middle = Self.part(white, 0.3)
        dim = Self.part(blend(a: ink, b: ground, t: 0.05), 0.3)
        pool = Self.part(accent, 0.14)
        wash = Self.part(ground, 0.3)
        halo = Self.part(accent, 0.1)
        shadow = Self.part(ink, 0.12)
        cast = [6, 18]
        glowEdge = 0.05
    }

    private static func part(_ color: Rgb, _ alpha: Float) -> SIMD4<Float> {
        [Float(color.r) / 255, Float(color.g) / 255, Float(color.b) / 255, alpha]
    }
}
