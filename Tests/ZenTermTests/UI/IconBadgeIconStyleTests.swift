import AppKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized)
@MainActor
final class IconBadgeIconStyleTests {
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
    private static let favicon = ProcessIcon.Look.favicon(NSImage(size: NSSize(width: 16, height: 16)))
    private static let looks: [ProcessIcon.Look] = [
        brand, artwork, favicon, .neutral, .muted, .faint, .purpose(.workspace), .purpose(.tab), .purpose(.pane),
        .purpose(.window), .accent, .catalog, .warning,
    ]

    private func use(style: GeneralConfig.IconStyle, accent: AccentSlot? = nil) {
        var config = GeneralConfig.builtIn
        config.iconStyle = style
        config.accentColor = accent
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

    private func tintedLook(_ look: ProcessIcon.Look) -> Drawn {
        let chrome = Theme.current.chrome
        let raised = chrome.chipRaised.nsColor
        switch look {
        case .brand(let fill, let glyph): return Drawn(fill: fill.nsColor, glyph: glyph.nsColor)
        case .artwork(let fill): return Drawn(fill: fill.nsColor, glyph: nil)
        case .favicon: return Drawn(fill: raised, glyph: nil)
        case .faint: return Drawn(fill: raised, glyph: chrome.ink(.normal), alpha: ChromeTheme.InkLevel.faint.alpha)
        case .muted: return Drawn(fill: raised, glyph: chrome.ink(.muted))
        default: break
        }
        guard let hue = hue(look) else { return Drawn(fill: raised, glyph: chrome.ink(.normal)) }
        return Drawn(
            fill: ChromeTheme.surface(tint: chrome.tint(hue, alpha: ChromeTheme.badgeTint), over: raised),
            glyph: hue.nsColor)
    }

    private func neutralLook(_ look: ProcessIcon.Look) -> Drawn {
        let chrome = Theme.current.chrome
        let raised = chrome.chipRaised.nsColor
        switch look {
        case .brand, .artwork, .favicon, .catalog, .faint, .muted: return tintedLook(look)
        case .warning, .accent:
            return Drawn(fill: raised, glyph: hue(look)?.nsColor ?? chrome.ink(.normal))
        default: return Drawn(fill: raised, glyph: chrome.ink(.normal))
        }
    }

    private func solidLook(_ look: ProcessIcon.Look, hue kindHue: AccentSlot? = nil) -> Drawn {
        let chrome = Theme.current.chrome
        let white = ChromeThemeDeriver.whiteGlyph.nsColor
        switch look {
        case .brand, .artwork, .favicon, .catalog, .faint, .muted: return tintedLook(look)
        case .warning: return Drawn(fill: chrome.deepenedWarning.nsColor, glyph: white)
        default: break
        }
        let slot =
            kindHue.flatMap { $0.family == chrome.accentSlot.family ? nil : $0 } ?? look.hue(beside: chrome.accentSlot)
        guard let slot else { return tintedLook(look) }
        return Drawn(fill: chrome.deepened(slot).nsColor, glyph: white)
    }

    @Test(arguments: [nil, AccentSlot.white, .black, .cyan])
    func solid_putsEveryHuedLookOnItsDeepenedHue_andTheRestAsInTinted(_ accent: AccentSlot?) {
        use(style: .solid, accent: accent)
        for look in Self.looks {
            #expect(drawn(badge(look)) == solidLook(look), "\(look)")
        }
    }

    @Test(arguments: [AccentSlot.blue, .yellow, .brightYellow])
    func solid_putsAKindOnItsDeepenedHue_unlessTheAccentSharesIt(_ accent: AccentSlot) {
        use(style: .solid, accent: accent)
        let chrome = Theme.current.chrome
        let drawnKind = drawn(badge(.neutral, hue: .yellow))
        if accent.family == .yellow {
            #expect(drawnKind == tintedLook(.neutral))
        } else {
            #expect(
                drawnKind == Drawn(fill: chrome.deepened(.yellow).nsColor, glyph: ChromeThemeDeriver.whiteGlyph.nsColor)
            )
        }
    }

    @Test func solid_leavesAKindsMutedAndFaintChipsAsInTinted() {
        use(style: .solid)
        #expect(drawn(badge(.muted, hue: .yellow)) == tintedLook(.muted))
        #expect(drawn(badge(.faint, hue: .yellow)) == tintedLook(.faint))
    }

    @Test(arguments: [AccentSlot.black, .white, .brightBlack, .brightWhite])
    func aBlackOrWhiteAccent_drawsTheAccentAndWorkspaceChipsNeutral_inEveryStyle(_ accent: AccentSlot) {
        for style in GeneralConfig.IconStyle.allCases {
            use(style: style, accent: accent)
            let neutral = drawn(badge(.neutral))
            #expect(drawn(badge(.accent)) == neutral, "\(style)")
            #expect(drawn(badge(.purpose(.workspace))) == neutral, "\(style)")
        }
    }

    @Test(arguments: [nil, AccentSlot.white, .cyan])
    func tinted_drawsEachLookFromTheThemeTokens(_ accent: AccentSlot?) {
        use(style: .tinted, accent: accent)
        for look in Self.looks {
            #expect(drawn(badge(look)) == tintedLook(look), "\(look)")
        }
    }

    @Test(arguments: [nil, AccentSlot.white, .black, .cyan])
    func neutral_drawsEveryThemedLookAsANeutralChip_keepingOnlyWarningAndAccentHues(_ accent: AccentSlot?) {
        use(style: .neutral, accent: accent)
        for look in Self.looks {
            #expect(drawn(badge(look)) == neutralLook(look), "\(look)")
        }
    }

    @Test func aChipGivenAStyle_drawsInIt_whateverTheConfigNames() {
        use(style: .neutral)
        let given = IconBadge(
            process: ProcessIcon(name: "Chip", mark: "folder", look: .purpose(.tab), scale: 1), size: .small,
            style: .solid)
        #expect(drawn(given) == solidLook(.purpose(.tab)))
        #expect(drawn(given) != neutralLook(.purpose(.tab)))
    }

    @Test func aStyleChange_redrawsABuiltChipOnReapply() {
        use(style: .tinted)
        let chip = badge(.purpose(.tab))
        let tinted = drawn(chip)
        use(style: .neutral)
        chip.reapplyTheme()
        #expect(drawn(chip) == neutralLook(.purpose(.tab)))
        #expect(drawn(chip) != tinted)
    }
}
