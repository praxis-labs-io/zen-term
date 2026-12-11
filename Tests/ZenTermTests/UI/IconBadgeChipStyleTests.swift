import AppKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized)
@MainActor
final class IconBadgeChipStyleTests {
    private let originalTheme = Theme.current
    private let originalConfig = GeneralConfig.current

    isolated deinit {
        Theme.setCurrentForTesting(originalTheme)
        GeneralConfig.setCurrentForTesting(originalConfig)
    }

    private struct Drawn: Equatable, CustomStringConvertible {
        let fill: [Int]
        let glyph: [Int]?
        let alpha: CGFloat

        init(fill: NSColor, glyph: NSColor?, alpha: CGFloat = 1) {
            self.fill = Self.rgba(fill)
            self.glyph = glyph.map(Self.rgba)
            self.alpha = alpha
        }

        private static func rgba(_ color: NSColor) -> [Int] {
            let srgb = color.usingColorSpace(.sRGB) ?? color
            return [srgb.redComponent, srgb.greenComponent, srgb.blueComponent, srgb.alphaComponent]
                .map { Int(($0 * 1000).rounded()) }
        }

        var description: String { "fill \(fill) glyph \(glyph.map(\.description) ?? "nil") alpha \(alpha)" }
    }

    private static let brand = ProcessIcon.Look.brand(
        fill: TerminalColor(red: 10, green: 20, blue: 30), glyph: TerminalColor(red: 200, green: 210, blue: 220))
    private static let artwork = ProcessIcon.Look.artwork(fill: TerminalColor(red: 40, green: 50, blue: 60))
    private static let looks: [ProcessIcon.Look] = [
        brand, artwork, .neutral, .muted, .faint, .purpose(.workspace), .purpose(.tab), .purpose(.pane),
        .purpose(.window), .accent, .catalog, .warning,
    ]

    private func use(style: GeneralConfig.ChipStyle, accent: AccentSlot? = nil, theme: String? = nil) {
        var config = GeneralConfig.builtIn
        config.chipStyle = style
        config.accentColor = accent
        config.themeName = theme
        GeneralConfig.setCurrentForTesting(config)
        Theme.setCurrentForTesting(
            ConfigLoader.loadAppTheme(configRoot: FileManager.default.temporaryDirectory, general: config))
    }

    private func badge(_ look: ProcessIcon.Look, hue: AccentSlot? = nil) -> IconBadge {
        IconBadge(
            process: ProcessIcon(name: "Chip", mark: "folder", look: look, scale: 1, hue: hue), size: .small)
    }

    private func drawn(_ badge: IconBadge) -> Drawn {
        Drawn(
            fill: NSColor(cgColor: badge.fillForTesting!)!, glyph: badge.iconTintForTesting, alpha: badge.alphaValue)
    }

    private func hue(_ look: ProcessIcon.Look) -> TerminalColor? {
        let chrome = Theme.current.chrome
        if look == .warning { return chrome.warning }
        return look.hue(beside: chrome.accentSlot).map { $0.color(in: Theme.current.terminal) }
    }

    private func lineLook(_ look: ProcessIcon.Look) -> Drawn {
        let chrome = Theme.current.chrome
        let raised = chrome.chipRaised.nsColor
        switch look {
        case .brand(let fill, let glyph): return Drawn(fill: fill.nsColor, glyph: glyph.nsColor)
        case .artwork(let fill): return Drawn(fill: fill.nsColor, glyph: nil)
        case .faint: return Drawn(fill: raised, glyph: chrome.ink(.normal), alpha: ChromeTheme.InkLevel.faint.alpha)
        case .muted: return Drawn(fill: raised, glyph: chrome.ink(.muted))
        default: break
        }
        guard let hue = hue(look) else { return Drawn(fill: raised, glyph: chrome.ink(.normal)) }
        return Drawn(
            fill: ChromeTheme.surface(tint: chrome.tint(hue, alpha: ChromeTheme.badgeTint), over: raised),
            glyph: hue.nsColor)
    }

    private func graphiteLook(_ look: ProcessIcon.Look) -> Drawn {
        let graphite = ChromeThemeDeriver.graphiteChip.nsColor
        let white = ChromeThemeDeriver.whiteGlyph.nsColor
        let icon = white.withAlphaComponent(0.9)
        switch look {
        case .brand, .artwork, .catalog: return lineLook(look)
        case .faint: return Drawn(fill: graphite, glyph: icon, alpha: ChromeTheme.InkLevel.faint.alpha)
        case .muted: return Drawn(fill: graphite, glyph: white.withAlphaComponent(0.45))
        case .warning: return Drawn(fill: graphite, glyph: Theme.current.chrome.liftedWarning.nsColor)
        case .accent:
            let chrome = Theme.current.chrome
            let slot = look.hue(beside: chrome.accentSlot)
            return Drawn(fill: graphite, glyph: slot.map { chrome.lifted($0).nsColor } ?? icon)
        default: return Drawn(fill: graphite, glyph: icon)
        }
    }

    private func solidLook(_ look: ProcessIcon.Look, hue kindHue: AccentSlot? = nil) -> Drawn {
        let chrome = Theme.current.chrome
        let white = ChromeThemeDeriver.whiteGlyph.nsColor
        switch look {
        case .brand, .artwork, .catalog, .faint, .muted: return lineLook(look)
        case .warning: return Drawn(fill: chrome.deepenedWarning.nsColor, glyph: white)
        default: break
        }
        let slot =
            kindHue.flatMap { $0.family == chrome.accentSlot.family ? nil : $0 } ?? look.hue(beside: chrome.accentSlot)
        guard let slot else { return lineLook(look) }
        return Drawn(fill: chrome.deepened(slot).nsColor, glyph: white)
    }

    @Test(arguments: [nil, AccentSlot.white, .black, .cyan])
    func lineSolid_putsEveryHuedLookOnItsDeepenedHue_andTheRestAsInLine(_ accent: AccentSlot?) {
        use(style: .lineSolid, accent: accent)
        for look in Self.looks {
            #expect(drawn(badge(look)) == solidLook(look), "\(look)")
        }
    }

    @Test(arguments: [AccentSlot.blue, .yellow, .brightYellow])
    func lineSolid_putsAKindOnItsDeepenedHue_unlessTheAccentSharesIt(_ accent: AccentSlot) {
        use(style: .lineSolid, accent: accent)
        let chrome = Theme.current.chrome
        let drawnKind = drawn(badge(.neutral, hue: .yellow))
        if accent.family == .yellow {
            #expect(drawnKind == lineLook(.neutral))
        } else {
            #expect(
                drawnKind == Drawn(fill: chrome.deepened(.yellow).nsColor, glyph: ChromeThemeDeriver.whiteGlyph.nsColor)
            )
        }
    }

    @Test func lineSolid_leavesAKindsMutedAndFaintChipsAsInLine() {
        use(style: .lineSolid)
        #expect(drawn(badge(.muted, hue: .yellow)) == lineLook(.muted))
        #expect(drawn(badge(.faint, hue: .yellow)) == lineLook(.faint))
    }

    @Test(arguments: [AccentSlot.black, .white, .brightBlack, .brightWhite])
    func aBlackOrWhiteAccent_drawsTheAccentAndWorkspaceChipsNeutral_inEveryStyle(_ accent: AccentSlot) {
        for style in GeneralConfig.ChipStyle.allCases {
            use(style: style, accent: accent)
            let neutral = drawn(badge(.neutral))
            #expect(drawn(badge(.accent)) == neutral, "\(style)")
            #expect(drawn(badge(.purpose(.workspace))) == neutral, "\(style)")
        }
    }

    @Test(arguments: [nil, AccentSlot.white, .cyan])
    func line_drawsEachLookFromTheThemeTokens(_ accent: AccentSlot?) {
        use(style: .line, accent: accent)
        for look in Self.looks {
            #expect(drawn(badge(look)) == lineLook(look), "\(look)")
        }
    }

    @Test(arguments: [nil, AccentSlot.white, .black, .cyan])
    func lineGraphite_drawsEveryThemedLookOnGraphite_andLeavesBrandArtworkAndCatalog(_ accent: AccentSlot?) {
        use(style: .lineGraphite, accent: accent)
        for look in Self.looks {
            #expect(drawn(badge(look)) == graphiteLook(look), "\(look)")
        }
    }

    @Test func lineGraphite_liftsAHueTooDarkForTheTile_onALightTheme() {
        use(style: .lineGraphite, accent: .yellow, theme: "github-light-default")
        let chrome = Theme.current.chrome
        #expect(chrome.liftedWarning != chrome.warning)
        #expect(chrome.lifted(.yellow) != AccentSlot.yellow.color(in: Theme.current.terminal))
        #expect(drawn(badge(.warning)) == graphiteLook(.warning))
        #expect(drawn(badge(.accent)) == graphiteLook(.accent))
    }

    @Test func aStyleChange_redrawsABuiltChipOnReapply() {
        use(style: .line)
        let chip = badge(.neutral)
        use(style: .lineGraphite)
        chip.reapplyTheme()
        #expect(drawn(chip) == graphiteLook(.neutral))
    }
}
