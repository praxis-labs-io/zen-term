import CoreGraphics
import TerminalKit
import ZenTermCore

enum ChromeThemeDeriver {
    static func derive(from terminal: TerminalTheme, accent: AccentSlot? = nil) -> ChromeTheme {
        let accentSlot = accent ?? .themeDefault
        let accent = accentSlot.color(in: terminal)
        let warning = AccentSlot.yellow.color(in: terminal)
        let frame = frame(for: terminal)
        return ChromeTheme(
            background: terminal.background,
            frame: frame,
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
            stateFillScale: terminal.background.isDark ? 1 : lightStateFill,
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
            faintInkAlpha: inkAlpha(.faint, of: terminal, on: frame),
            mutedInkAlpha: inkAlpha(.muted, of: terminal, on: frame),
            subtleInkAlpha: inkAlpha(.subtle, of: terminal, on: frame))
    }

    // L* a light window's shell sits below its panes, so a pane reads as a sheet lying on it.
    static let frameShade = 3.0

    static let lightStateFill: CGFloat = 0.7

    static func frame(for terminal: TerminalTheme) -> TerminalColor {
        let background = terminal.background
        guard !background.isDark else { return background }
        let base = lightness(of: background)
        var low = 0.0
        var high = 1.0
        for _ in 0..<40 {
            let mid = (low + high) / 2
            if base - lightness(of: blend(black, background, mid)) < frameShade { low = mid } else { high = mid }
        }
        return blend(black, background, high)
    }

    // WCAG's floors for a graphic, body text and enhanced text, held where a theme's own contrast reaches them.
    static func inkContrastFloor(_ level: ChromeTheme.InkLevel) -> Double {
        switch level {
        case .faint: return 3
        case .muted: return 4.5
        case .subtle: return 7
        case .normal: return 1
        }
    }

    // Each level's contrast on Zen Ink, as a power of the full ink's: the share a light theme's level takes of its own.
    static func inkContrastShare(_ level: ChromeTheme.InkLevel) -> Double {
        let reference = Theme.zenInk
        let ink = blend(reference.foreground, reference.background, Double(level.alpha))
        return log(contrastRatio(ink, reference.background))
            / log(contrastRatio(reference.foreground, reference.background))
    }

    static func inkContrastGoal(_ level: ChromeTheme.InkLevel, full: Double) -> Double {
        let share = inkContrastShare(level)
        let above = ChromeTheme.InkLevel.allCases.drop { $0 != level }.dropFirst().first ?? level
        let ceiling = pow(full, (share + inkContrastShare(above)) / 2)
        return min(max(pow(full, share), inkContrastFloor(level)), ceiling)
    }

    static func inkAlpha(_ level: ChromeTheme.InkLevel, of terminal: TerminalTheme, on ground: TerminalColor)
        -> CGFloat
    {
        guard !terminal.background.isDark, level != .normal else { return level.alpha }
        let goal = inkContrastGoal(level, full: contrastRatio(terminal.foreground, ground))
        var low = Double(level.alpha)
        var high = 1.0
        guard contrastRatio(blend(terminal.foreground, ground, low), ground) < goal else { return level.alpha }
        for _ in 0..<40 {
            let mid = (low + high) / 2
            if contrastRatio(blend(terminal.foreground, ground, mid), ground) < goal { low = mid } else { high = mid }
        }
        return CGFloat(high)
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
        relativeLuminance(
            red: linearBytes[Int(color.red)], green: linearBytes[Int(color.green)], blue: linearBytes[Int(color.blue)])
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
        let goal = Double(background.isDark ? tier.darkening : tier.lightDarkening)
        let base = lightness(of: background)
        guard base - lightness(of: background, shadedBy: cap) >= goal else { return tier.maxAlpha }
        var low = 0.0
        var high = cap
        for _ in 0..<60 {
            let mid = (low + high) / 2
            if base - lightness(of: background, shadedBy: mid) < goal { low = mid } else { high = mid }
        }
        return CGFloat(high)
    }

    /// A light theme's foreground is darker than its window, so it lifts toward white instead.
    private static let lightCeiling = TerminalColor(red: 255, green: 255, blue: 255)

    static let whiteGlyph = TerminalColor(red: 255, green: 255, blue: 255)

    // WCAG AA's floor for body text: a solid chip's white icon holds it against its tile.
    static let solidGlyphContrast = 4.5
    private static let black = TerminalColor(red: 0, green: 0, blue: 0)

    // The action face is brightest beneath the label. Preserve the accent until it loses text contrast.
    static func showcaseInk(_ chrome: ChromeTheme) -> TerminalColor {
        let top = blend(chrome.foreground, chrome.background, Double(ChromeTheme.hairline))
        let face = blend(chrome.accent, top, Double(ChromeTheme.FillLevel.active.alpha))
        for step in 0..<100 {
            let ink = blend(chrome.foreground, chrome.accent, Double(step) / 100)
            if contrastRatio(ink, face) >= solidGlyphContrast { return ink }
        }
        return chrome.foreground
    }

    static func deepened(_ hue: TerminalColor) -> TerminalColor {
        shifted(hue, toward: black, against: [whiteGlyph])
    }

    static func calloutFill(_ hue: TerminalColor, on background: TerminalColor) -> TerminalColor {
        blend(hue, background, Double(ChromeTheme.calloutTint))
    }

    // Toward black or white, not the theme's foreground, which misses the contrast itself on some themes.
    static func legible(_ hue: TerminalColor, on surfaces: [TerminalColor]) -> TerminalColor {
        let pole = lowestContrast(black, surfaces) > lowestContrast(whiteGlyph, surfaces) ? black : whiteGlyph
        return shifted(hue, toward: pole, against: surfaces)
    }

    private static func lowestContrast(_ color: TerminalColor, _ surfaces: [TerminalColor]) -> Double {
        surfaces.map { contrastRatio(color, $0) }.min() ?? .infinity
    }

    private static func shifted(
        _ hue: TerminalColor, toward pole: TerminalColor, against surfaces: [TerminalColor]
    ) -> TerminalColor {
        guard lowestContrast(hue, surfaces) < solidGlyphContrast else { return hue }
        var low = 1
        var high = 100
        while low < high {
            let mid = (low + high) / 2
            let shade = blend(pole, hue, Double(mid) / 100)
            if lowestContrast(shade, surfaces) < solidGlyphContrast { low = mid + 1 } else { high = mid }
        }
        return blend(pole, hue, Double(low) / 100)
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
        let base = lightness(of: background)
        let available = lightness(of: toward) - base
        guard available > 0 else { return background }
        let goal = min(steps, background.isDark ? available * inkClearance : available)
        guard available > goal else { return toward }
        var low = 0.0
        var high = 1.0
        for _ in 0..<40 {
            let mid = (low + high) / 2
            if lightness(of: blend(toward, background, mid)) - base < goal { low = mid } else { high = mid }
        }
        return blend(toward, background, high)
    }

    static func lightness(of color: TerminalColor) -> Double {
        lightness(relativeLuminance(of: color))
    }

    private static func lightness(of color: TerminalColor, shadedBy alpha: Double) -> Double {
        let transmission = 1 - alpha
        return lightness(
            relativeLuminance(
                red: linearChannel(Double(color.red) * transmission),
                green: linearChannel(Double(color.green) * transmission),
                blue: linearChannel(Double(color.blue) * transmission)))
    }

    private static func relativeLuminance(red: Double, green: Double, blue: Double) -> Double {
        0.2126 * red + 0.7152 * green + 0.0722 * blue
    }

    private static let linearBytes = (0...255).map { linearChannel(Double($0)) }

    private static func linearChannel(_ value: Double) -> Double {
        let c = value / 255
        return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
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

    static func blend(_ a: TerminalColor, _ b: TerminalColor, _ t: Double) -> TerminalColor {
        func mix(_ ca: UInt8, _ cb: UInt8) -> UInt8 {
            UInt8((Double(ca) * t + Double(cb) * (1 - t)).rounded())
        }
        return TerminalColor(
            red: mix(a.red, b.red),
            green: mix(a.green, b.green),
            blue: mix(a.blue, b.blue))
    }
}
