import AppKit
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
@Suite(.leakChecked, .reducedMotion, .scopedAppConfig)
struct CommandPaletteFavoritesTests {
    private final class Runs { var actions: [PaletteCommand.Action] = [] }

    private static let chords: [KeyAction] = [
        .command(.newTab), .command(.renameTab), .command(.closeTab), .command(.closePane), .command(.newToolFloat),
    ]

    private func setFavorites(_ favorites: [KeyAction]) {
        var config = GeneralConfig.builtIn
        config.favoriteCommands = favorites
        GeneralConfig.setCurrentForTesting(config)
    }

    private func palette(
        _ commands: [PaletteCommand] = chords.map { CommandCatalog.spec(for: $0) }, runs: Runs = Runs()
    ) -> CommandPaletteOverlay {
        let overlay = CommandPaletteOverlay(
            commands: { commands }, capturer: FakeKeybindCapturer(), onRun: { runs.actions.append($0) },
            onDismiss: {})
        overlay.translatesAutoresizingMaskIntoConstraints = true
        overlay.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
        return overlay
    }

    private func titles(_ overlay: CommandPaletteOverlay) -> [String] {
        (0..<overlay.numberOfRows()).compactMap { index in
            if let title = overlay.menuTitle(at: index) { return title }
            let identity = overlay.rowIdentity(at: index)?.base as? [String]
            return identity.map { "# \($0[1])" }
        }
    }

    private func select(_ title: String, in overlay: CommandPaletteOverlay) throws {
        let index = try #require(titles(overlay).firstIndex(of: title))
        overlay.reselect(byIdentity: overlay.rowIdentity(at: index), near: index)
    }

    @Test func favoritesLead_inTheirOrder_andLeaveTheirGroups() {
        setFavorites([.command(.closePane), .selectWorkspace(5), .command(.renameTab)])
        #expect(
            titles(palette()) == [
                "# Favorites", "Close Pane", "Rename Tab", "# Tabs", "New Tab", "Close Tab", "# Tools",
                "New Tool Float…",
            ])
    }

    @Test(arguments: [[], [KeyAction.selectWorkspace(5)]])
    func withNoFavoriteAvailable_thereIsNoHeading(_ favorites: [KeyAction]) {
        setFavorites(favorites)
        #expect(titles(palette()).filter { $0.hasPrefix("#") } == ["# Tabs", "# Panes", "# Tools"])
    }

    @Test func aSearch_ranksTheSameWithFavorites() {
        let plain = palette()
        plain.applyFilter(query: "t")
        let expected = titles(plain)
        #expect(expected.count > 2)

        setFavorites([.command(.newToolFloat), .command(.closeTab)])
        let favored = palette()
        favored.applyFilter(query: "t")
        #expect(titles(favored) == expected)
    }

    @Test func theMenu_offersTheOppositeOfWhatTheCommandIs() throws {
        setFavorites([.command(.closeTab)])
        let runs = Runs()
        let overlay = palette(runs: runs)
        for (title, item, action) in [
            ("Close Tab", "Unfavorite", PaletteCommand.Action.setFavorite(.command(.closeTab), false)),
            ("New Tab", "Favorite", .setFavorite(.command(.newTab), true)),
        ] {
            try select(title, in: overlay)
            let items = Array(overlay.menuGroups(at: overlay.selected).joined())
            #expect(items.map(\.title) == ["Run", item, "Change Shortcut…"])
            items[1].run()
            #expect(runs.actions.last == action)
        }
    }

    @Test func aCommandMadeAFavorite_staysSelectedInItsNewPlace() throws {
        setFavorites([.command(.newToolFloat)])
        let overlay = palette()
        try select("Close Pane", in: overlay)

        setFavorites([.command(.newToolFloat), .command(.closePane)])
        overlay.reapply(.favorites)

        #expect(overlay.menuTitle(at: overlay.selected) == "Close Pane")
        #expect(titles(overlay).prefix(3).contains("Close Pane"))
    }

    @Test(arguments: [
        ([KeyAction.command(.newToolFloat), .command(.closePane), .command(.renameTab)], "Rename Tab"),
        ([.command(.newToolFloat), .command(.renameTab), .command(.closePane)], "Rename Tab"),
        ([.command(.closePane)], "New Tab"),
    ])
    func anUnfavoritedCommand_leavesTheSelectionWhereItWas(
        _ favorites: [KeyAction], _ selected: String
    ) throws {
        setFavorites(favorites)
        let overlay = palette()
        try select("Close Pane", in: overlay)

        setFavorites(favorites.filter { $0 != .command(.closePane) })
        overlay.reapply(.favorites)

        #expect(overlay.menuTitle(at: overlay.selected) == selected)
    }

    @Test func aFavoritesChange_leavesTheOtherPickersAlone() {
        let picker = AgentPickerOverlay(items: [], onFocus: { _ in }, onClose: { _ in }, onDismiss: {})
        #expect(!picker.readsConfig.contains(.favorites))
        #expect(palette().readsConfig.isSuperset(of: [.favorites, .keymap, .floats]))
    }
}
