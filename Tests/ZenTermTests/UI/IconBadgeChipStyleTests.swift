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

    private func use(style: GeneralConfig.ChipStyle, accent: AccentSlot? = nil) {
        var config = GeneralConfig.builtIn
        config.chipStyle = style
        config.accentColor = accent
        GeneralConfig.setCurrentForTesting(config)
        Theme.setCurrentForTesting(
            ConfigLoader.loadAppTheme(configRoot: FileManager.default.temporaryDirectory, general: config))
    }

    private func badge(_ look: ProcessIcon.Look) -> IconBadge {
        IconBadge(
            process: ProcessIcon(name: "Chip", mark: "folder", look: look, scale: 1), size: .small)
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
        case .warning, .accent: return Drawn(fill: graphite, glyph: hue(look)?.nsColor ?? icon)
        default: return Drawn(fill: graphite, glyph: icon)
        }
    }

    @Test(arguments: [nil, AccentSlot.white, .cyan])
    func line_drawsEachLookFromTheThemeTokens(_ accent: AccentSlot?) {
        use(style: .line, accent: accent)
        for look in Self.looks {
            #expect(drawn(badge(look)) == lineLook(look), "\(look)")
        }
    }

    @Test(arguments: [nil, AccentSlot.white, .cyan])
    func lineGraphite_drawsEveryThemedLookOnGraphite_andLeavesBrandArtworkAndCatalog(_ accent: AccentSlot?) {
        use(style: .lineGraphite, accent: accent)
        for look in Self.looks {
            #expect(drawn(badge(look)) == graphiteLook(look), "\(look)")
        }
    }

    @Test func aStyleChange_redrawsABuiltChipOnReapply() {
        use(style: .line)
        let chip = badge(.neutral)
        use(style: .lineGraphite)
        chip.reapplyTheme()
        #expect(drawn(chip) == graphiteLook(.neutral))
    }
}
