import CoreGraphics
import TerminalKit

enum ChromeThemeDeriver {
    static func derive(from terminal: TerminalTheme, accent: AccentSlot? = nil) -> ChromeTheme {
        let accentSlot = accent ?? .themeDefault
        let accent = accentSlot.color(in: terminal)
        let warning = AccentSlot.yellow.color(in: terminal)
        return ChromeTheme(
            background: terminal.background,
            foreground: terminal.foreground,
            info: AccentSlot.blue.color(in: terminal),
            warning: warning,
            destructive: AccentSlot.red.color(in: terminal),
            accent: accent,
            accentSlot: accentSlot,
            onAccent: onAccent(for: accent, in: terminal),
            working: AccentSlot.yellow.color(in: terminal),
            done: AccentSlot.blue.color(in: terminal),
            blocked: AccentSlot.red.color(in: terminal),
            positive: AccentSlot.green.color(in: terminal),
            cursor: accent,
            fillScale: fillScale(for: terminal),
            overlayShadowAlpha: shadowAlpha(on: terminal.background, tier: .overlay),
            floatShadowAlpha: shadowAlpha(on: terminal.background, tier: .float),
            modalShadowAlpha: shadowAlpha(on: terminal.background, tier: .modal),
            overlayRaised: raisedFill(for: terminal, tier: .overlay),
            floatRaised: raisedFill(for: terminal, tier: .float),
            modalRaised: raisedFill(for: terminal, tier: .modal),
            chipRaised: raisedFill(for: terminal, lifting: chipLightening),
            deepenedHues: AccentSlot.allCases.sorted { $0.ansiIndex < $1.ansiIndex }
                .map { deepened($0.color(in: terminal)) },
            deepenedWarning: deepened(warning),
            liftedHues: AccentSlot.allCases.sorted { $0.ansiIndex < $1.ansiIndex }
                .map { lifted($0.color(in: terminal)) },
            liftedWarning: lifted(warning))
    }

    private static func onAccent(for accent: TerminalColor, in terminal: TerminalTheme) -> TerminalColor {
        contrastRatio(terminal.background, accent) >= contrastRatio(terminal.foreground, accent)
            ? terminal.background : terminal.foreground
    }

    static func contrastRatio(_ first: TerminalColor, _ second: TerminalColor) -> Double {
        let (a, b) = (relativeLuminance(of: first), relativeLuminance(of: second))
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    private static func relativeLuminance(of color: TerminalColor) -> Double {
        relativeLuminance(channels(of: color))
    }

    private static func channels(of color: TerminalColor) -> [Double] {
        [color.red, color.green, color.blue].map(Double.init)
    }

    /// A fixed anchor, not the catalog's median, so adding a theme doesn't re-weight the others.
    private static let referenceSeparation: CGFloat = 0.714

    static func fillScale(for terminal: TerminalTheme) -> CGFloat {
        let separation = abs(perceivedLuminance(terminal.foreground) - perceivedLuminance(terminal.background))
        guard separation > 0.01 else { return 1.8 }
        return min(1.8, max(1, referenceSeparation / separation))
    }

    /// The formula `TerminalColor.isDark` uses, so both read a color the same way.
    private static func perceivedLuminance(_ color: TerminalColor) -> CGFloat {
        0.299 * CGFloat(color.red) / 255 + 0.587 * CGFloat(color.green) / 255
            + 0.114 * CGFloat(color.blue) / 255
    }

    static func shadowAlpha(on background: TerminalColor, tier: FloatShadow.Tier) -> CGFloat {
        let cap = Double(tier.maxAlpha)
        let goal = Double(tier.darkening)
        guard darkening(of: background, alpha: cap) >= goal else { return tier.maxAlpha }
        var low = 0.0
        var high = cap
        for _ in 0..<60 {
            let mid = (low + high) / 2
            if darkening(of: background, alpha: mid) < goal { low = mid } else { high = mid }
        }
        return CGFloat(high)
    }

    /// A light theme's foreground is darker than its window, so it lifts toward white instead.
    private static let lightCeiling = TerminalColor(red: 255, green: 255, blue: 255)

    // The graphite chip style is one dark tile on every theme, so it stays dark on a light one.
    static let graphiteChip = TerminalColor(red: 58, green: 58, blue: 60)
    static let whiteGlyph = TerminalColor(red: 255, green: 255, blue: 255)
    static let graphiteGlyph: CGFloat = 0.9
    static let graphiteMutedGlyph: CGFloat = 0.45

    // WCAG AA's floor for body text: a line-solid chip's white icon holds it against its tile.
    static let solidGlyphContrast = 4.5
    private static let black = TerminalColor(red: 0, green: 0, blue: 0)

    static func deepened(_ hue: TerminalColor) -> TerminalColor {
        for step in 0..<100 {
            let tile = blend(black, hue, Double(step) / 100)
            if contrastRatio(whiteGlyph, tile) >= solidGlyphContrast { return tile }
        }
        return black
    }

    // WCAG's floor for icons: a line-graphite chip's colored icon holds it against the graphite tile.
    static let graphiteIconContrast = 3.0

    static func lifted(_ hue: TerminalColor) -> TerminalColor {
        for step in 0..<100 {
            let icon = blend(whiteGlyph, hue, Double(step) / 100)
            if contrastRatio(icon, graphiteChip) >= graphiteIconContrast { return icon }
        }
        return whiteGlyph
    }

    // Ink is the foreground at an alpha, so a dark float lifts at most this share of the way toward it.
    static let inkClearance = 0.5

    // A process chip with no brand stands a step above the floats, so it reads as an object on the bar.
    static let chipLightening = 12.0

    static func raisedFill(for terminal: TerminalTheme, tier: FloatShadow.Tier) -> TerminalColor {
        raisedFill(for: terminal, lifting: Double(tier.lightening))
    }

    private static func raisedFill(for terminal: TerminalTheme, lifting steps: Double) -> TerminalColor {
        let background = terminal.background
        let toward = background.isDark ? terminal.foreground : lightCeiling
        let available = lightening(of: background, to: toward)
        guard available > 0 else { return background }
        let goal = min(steps, background.isDark ? available * inkClearance : available)
        guard available > goal else { return toward }
        var low = 0.0
        var high = 1.0
        for _ in 0..<40 {
            let mid = (low + high) / 2
            if lightening(of: background, to: blend(toward, background, mid)) < goal { low = mid } else { high = mid }
        }
        return blend(toward, background, high)
    }

    private static func lightening(of background: TerminalColor, to color: TerminalColor) -> Double {
        lightness(of: color) - lightness(of: background)
    }

    static func lightness(of color: TerminalColor) -> Double {
        lightness(relativeLuminance(of: color))
    }

    private static func darkening(of background: TerminalColor, alpha: Double) -> Double {
        lightness(relativeLuminance(of: background))
            - lightness(relativeLuminance(channels(of: background).map { $0 * (1 - alpha) }))
    }

    private static func relativeLuminance(_ channels: [Double]) -> Double {
        let linear = channels.map { value -> Double in
            let c = value / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }

    private static func lightness(_ luminance: Double) -> Double {
        let f = luminance > 216.0 / 24389 ? cbrt(luminance) : (24389.0 / 27 * luminance + 16) / 116
        return 116 * f - 16
    }

    static func withHighlightColors(_ terminal: TerminalTheme, chrome: ChromeTheme) -> TerminalTheme {
        var theme = terminal
        theme.cursor = chrome.cursor
        theme.selectionForeground = terminal.selectionForeground ?? terminal.foreground
        theme.searchForeground = terminal.searchForeground ?? terminal.foreground
        theme.searchBackground =
            terminal.searchBackground ?? blend(chrome.accent, terminal.background, 0.35)
        theme.searchSelectedForeground = terminal.searchSelectedForeground ?? terminal.background
        theme.searchSelectedBackground = terminal.searchSelectedBackground ?? chrome.accent
        return theme
    }

    private static func blend(_ a: TerminalColor, _ b: TerminalColor, _ t: Double) -> TerminalColor {
        func mix(_ ca: UInt8, _ cb: UInt8) -> UInt8 {
            UInt8((Double(ca) * t + Double(cb) * (1 - t)).rounded())
        }
        return TerminalColor(
            red: mix(a.red, b.red),
            green: mix(a.green, b.green),
            blue: mix(a.blue, b.blue))
    }
}
