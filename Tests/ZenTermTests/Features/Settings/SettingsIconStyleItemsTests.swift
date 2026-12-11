import AppKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized)
@MainActor
final class SettingsIconStyleItemsTests {
    private let originalTheme = Theme.current
    private let originalConfig = GeneralConfig.current
    private static let styles = GeneralConfig.IconStyle.allCases

    isolated deinit {
        Theme.setCurrentForTesting(originalTheme)
        GeneralConfig.setCurrentForTesting(originalConfig)
    }

    private struct Paint: Hashable {
        let fill: [Int]
        let glyph: [Int]?

        init(_ badge: IconBadge) {
            fill = Self.rgba(badge.fillForTesting.flatMap { NSColor(cgColor: $0) } ?? .clear)
            glyph = badge.iconTintForTesting.map(Self.rgba)
        }

        private static func rgba(_ color: NSColor) -> [Int] {
            let srgb = color.usingColorSpace(.sRGB) ?? color
            return [srgb.redComponent, srgb.greenComponent, srgb.blueComponent, srgb.alphaComponent]
                .map { Int(($0 * 1000).rounded()) }
        }
    }

    private func configure(_ style: GeneralConfig.IconStyle, accent: AccentSlot? = nil) {
        var config = GeneralConfig.builtIn
        config.iconStyle = style
        config.accentColor = accent
        GeneralConfig.setCurrentForTesting(config)
        Theme.setCurrentForTesting(
            ConfigLoader.loadAppTheme(configRoot: FileManager.default.temporaryDirectory, general: config))
    }

    private func configuredWorkspaceChip(_ style: GeneralConfig.IconStyle, accent: AccentSlot? = nil) -> Paint {
        configure(style, accent: accent)
        return Paint(IconBadge(process: .workspace, size: .small))
    }

    @Test(arguments: GeneralConfig.IconStyle.allCases)
    func eachItem_drawsAWorkspaceChipInItsOwnStyle_notTheConfiguredOne(_ configured: GeneralConfig.IconStyle) throws {
        let expected = Self.styles.map { configuredWorkspaceChip($0) }
        #expect(Set(expected).count == Self.styles.count, "a Workspace chip draws differently in every style")
        configure(configured)

        let items = SettingsAppearanceSection.iconStyleItems(selected: 0)
        #expect(items.map(\.title) == ["Solid", "Tinted", "Neutral"])
        for (index, item) in items.enumerated() {
            let row = ListRow(ListRow.Content(title: item.title, leading: item.leading)) {}
            let chip = try #require(row.processBadgeForTesting)
            #expect(chip.process == .workspace)
            #expect(Paint(chip) == expected[index], "the \(item.title) row with \(configured) configured")

            let dropdown = Dropdown(
                items: SettingsAppearanceSection.iconStyleItems(selected: index), selectedIndex: index
            ) { _ in }
            let button = try #require(dropdown.leadingGlyphForTesting as? IconBadge)
            #expect(
                Paint(button) == expected[index], "the closed button on \(item.title) with \(configured) configured")
        }
    }

    @Test func theClosedButtonsChip_redrawsOnAnAccentChange() throws {
        let magenta = configuredWorkspaceChip(.tinted, accent: .magenta)
        configure(.solid, accent: .cyan)
        let tinted = try #require(GeneralConfig.IconStyle.allCases.firstIndex(of: .tinted))
        let dropdown = Dropdown(
            items: SettingsAppearanceSection.iconStyleItems(selected: tinted), selectedIndex: tinted
        ) { _ in }
        let cyan = Paint(try #require(dropdown.leadingGlyphForTesting as? IconBadge))
        #expect(cyan != magenta)

        configure(.solid, accent: .magenta)
        dropdown.reapplyTheme()

        #expect(Paint(try #require(dropdown.leadingGlyphForTesting as? IconBadge)) == magenta)
    }
}
