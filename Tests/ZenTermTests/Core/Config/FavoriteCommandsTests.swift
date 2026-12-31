import Foundation
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .scopedAppConfig)
@MainActor
struct FavoriteCommandsTests {
    private static let lazygit = KeyAction.toggleFloat("lazygit")

    private func makeRoot(_ config: String) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("favorites-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try config.write(to: root.appendingPathComponent("config"), atomically: true, encoding: .utf8)
        return root
    }

    private func float(_ title: String) -> ToolFloat {
        ToolFloat(
            id: ToolFloatConfig.slug(forTitle: title), order: 1, title: title, icon: "hammer", command: "true",
            dir: nil, widthFraction: 0.6, heightFraction: 0.6, requiresGitRepo: false, persist: .window,
            toggle: KeyChord(command: true, control: true, key: "p"))
    }

    private func save(_ command: KeyAction, isFavorite: Bool, in root: URL) async -> [ToastContent] {
        var toasts: [ToastContent] = []
        FavoriteCommands.save(command, isFavorite: isFavorite) { toasts.append($0) }
        await withCheckedContinuation { finished in
            ConfigLoader.write(configRoot: root, { _ in }) { _ in finished.resume() }
        }
        return toasts
    }

    @Test func parsing_keepsTheOrder_andDropsRepeats() {
        let config = GeneralConfigParser.parse(
            "favorite-commands = reload_config , ,new_tab,reload_config, toggle_float:gone,\n", fallback: .builtIn)
        #expect(config.favoriteCommands == [.command(.reloadConfig), .command(.newTab), .toggleFloat("gone")])
        #expect(config.configDiagnostics.isEmpty, "a tool float that is not there now is kept without a report")
    }

    @Test func namesThePaletteNeverLists_areReported_andTheRestApply() {
        let config = GeneralConfigParser.parse(
            "favorite-commands = new_tab, nonsense, find_next, toggle_float:My_Tool, close_pane\n",
            fallback: .builtIn)
        #expect(config.favoriteCommands == [.command(.newTab), .command(.closePane)])
        #expect(
            config.configDiagnostics
                == ["nonsense", "find_next", "toggle_float:My_Tool"].map {
                    ConfigDiagnostic(
                        scope: .setting(key: "favorite-commands"),
                        problem: .ignoredListItem(got: $0, expected: "an action in the command palette"))
                })
    }

    @Test func aSave_keepsAnEditMadeByHand_andWritesTheLineThatCounts() async throws {
        let root = try makeRoot("favorite-commands = new_tab\n")
        defer { try? FileManager.default.removeItem(at: root) }
        ConfigLoader.defaultRootOverrideForTesting = root
        GeneralConfig.reloadCurrent()
        let file = root.appendingPathComponent("config")
        try "favorite-commands = new_tab\nfavorite-commands = close_tab, toggle_float:gone\n"
            .write(to: file, atomically: true, encoding: .utf8)

        #expect(await save(.command(.closePane), isFavorite: true, in: root).isEmpty)

        #expect(
            GeneralConfig.current.favoriteCommands == [.command(.closeTab), .toggleFloat("gone"), .command(.closePane)])
    }

    @Test func adding_goesLast_andRemoving_keepsTheOrder() {
        let start: [KeyAction] = [.command(.reloadConfig), .selectWorkspace(9), Self.lazygit]

        #expect(FavoriteCommands.setting(.command(.newTab), isFavorite: true, in: start) == start + [.command(.newTab)])
        #expect(FavoriteCommands.setting(Self.lazygit, isFavorite: true, in: start) == start)
        #expect(
            FavoriteCommands.setting(.command(.reloadConfig), isFavorite: false, in: start) == [
                .selectWorkspace(9), Self.lazygit,
            ])
    }

    @Test func theWrittenLine_readsBackAsTheSameList() {
        let favorites: [KeyAction] = [.command(.newPageTab), Self.lazygit, .selectTab(3)]
        let line = "\(FavoriteCommands.key) = \(FavoriteCommands.configValue(favorites) ?? "")"

        #expect(GeneralConfigParser.parse(line, fallback: .builtIn).favoriteCommands == favorites)
    }

    @Test func everyPaletteCommand_readsBackFromItsActionName() {
        var config = GeneralConfig.builtIn
        config.floats = [float("My Probe")]
        GeneralConfig.setCurrentForTesting(config)
        let chords = [true, false].flatMap { isOn in
            CommandCatalog.commands(tabCount: 9, workspaceCount: 9, keepAwakeIsOn: isOn, agentsWorking: true)
                .compactMap(\.chord)
        }
        #expect(chords.contains(.toggleFloat("my-probe")))
        for chord in chords {
            let line = "\(FavoriteCommands.key) = \(chord.token())"
            #expect(
                GeneralConfigParser.parse(line, fallback: .builtIn).favoriteCommands == [chord],
                "\(chord.token())")
        }
    }

    @Test func renaming_takesTheOldPlace_andDropsARepeat() {
        let line = "toggle_float:git, new_tab, toggle_float:lazygit, close_tab"

        #expect(renamed("lazygit", to: "tig", in: line) == "toggle_float:git, new_tab, toggle_float:tig, close_tab")
        #expect(renamed("lazygit", to: "git", in: line) == "new_tab, toggle_float:git, close_tab")
    }

    @Test func savingAFloat_thatIsNoFavorite_orKeepsItsName_leavesTheLineAsWritten() {
        let line = "nonsense,new_tab , toggle_float:lazygit"

        #expect(renamed("btop", to: "htop", in: line) == line)
        #expect(renamed("btop", to: "htop", in: nil) == nil)
        #expect(FavoriteCommands.renamingFloat("lazygit", to: "lazygit").isEmpty)
        #expect(FavoriteCommands.renamingFloat(nil, to: "lazygit").isEmpty)
    }

    private func renamed(_ old: String, to new: String, in line: String?) -> String? {
        FavoriteCommands.renamingFloat(old, to: new)[FavoriteCommands.key]?(line)
    }

    @Test func aRename_andItsFavorite_landInOneWrite() throws {
        let root = try makeRoot(
            """
            favorite-commands = new_tab, toggle_float:lazygit, close_tab
            float = title:Lazygit command:lazygit key:cmd+ctrl+p

            """)
        defer { try? FileManager.default.removeItem(at: root) }

        try ConfigWriter.apply(
            edits: FavoriteCommands.renamingFloat("lazygit", to: "git-ui"),
            floatUpserts: [float("Git UI")], floatRemovals: ["lazygit"], configRoot: root)

        let saved = ConfigLoader.loadGeneralConfig(configRoot: root)
        #expect(saved.floats.map(\.id) == ["git-ui"])
        #expect(saved.favoriteCommands == [.command(.newTab), .toggleFloat("git-ui"), .command(.closeTab)])
    }

    @Test func quickEdits_allLand_keepHiddenFavorites_andTheLastRemovalRemovesTheLine() async throws {
        let root = try makeRoot("favorite-commands = toggle_float:gone, new_tab\nfont-size = 15\n")
        defer { try? FileManager.default.removeItem(at: root) }
        ConfigLoader.defaultRootOverrideForTesting = root
        GeneralConfig.reloadCurrent()

        FavoriteCommands.save(.command(.closeTab), isFavorite: true) { _ in }
        FavoriteCommands.save(.command(.closePane), isFavorite: true) { _ in }
        #expect(await save(.command(.newTab), isFavorite: false, in: root).isEmpty)
        #expect(
            GeneralConfig.current.favoriteCommands == [.toggleFloat("gone"), .command(.closeTab), .command(.closePane)])

        FavoriteCommands.save(.toggleFloat("gone"), isFavorite: false) { _ in }
        FavoriteCommands.save(.command(.closeTab), isFavorite: false) { _ in }
        #expect(await save(.command(.closePane), isFavorite: false, in: root).isEmpty)
        let text = try String(contentsOf: root.appendingPathComponent("config"), encoding: .utf8)
        #expect(text == "font-size = 15\n")
    }

    @Test func aFailedSave_isAToast_andChangesNothing() async throws {
        let root = try makeRoot("")
        defer { try? FileManager.default.removeItem(at: root) }
        ConfigLoader.defaultRootOverrideForTesting = root.appendingPathComponent("config")
        var config = GeneralConfig.builtIn
        config.favoriteCommands = [.command(.newTab)]
        GeneralConfig.setCurrentForTesting(config)

        let toasts = await save(.command(.closeTab), isFavorite: true, in: root)

        #expect(toasts.map(\.title) == ["Couldn't Save Favorites"])
        #expect(GeneralConfig.current.favoriteCommands == [.command(.newTab)])
    }
}
