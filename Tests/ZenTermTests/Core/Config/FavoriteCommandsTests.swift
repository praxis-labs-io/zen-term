import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .scopedAppConfig)
@MainActor
struct FavoriteCommandsTests {
    private static let lazygit = KeyInterceptor.ReservedChord.toggleToolFloat("lazygit")

    private func makeRoot(_ config: String) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("favorites-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try config.write(to: root.appendingPathComponent("config"), atomically: true, encoding: .utf8)
        return root
    }

    private func float(_ title: String) -> ToolFloat {
        ToolFloat(
            id: ToolFloatParser.slug(forTitle: title), order: 1, title: title, icon: "hammer", command: "true",
            dir: nil, widthFraction: 0.6, heightFraction: 0.6, requiresGitRepo: false, persist: .window,
            toggle: Chord(command: true, control: true, key: "p"))
    }

    private func save(_ command: KeyInterceptor.ReservedChord, isFavorite: Bool, in root: URL) async -> [ToastContent] {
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
        #expect(config.favoriteCommands == [.reloadConfig, .newTab, .toggleToolFloat("gone")])
        #expect(config.configDiagnostics.isEmpty, "a tool float that is not there now is kept without a report")
    }

    @Test func namesThePaletteNeverLists_areReported_andTheRestApply() {
        let config = GeneralConfigParser.parse(
            "favorite-commands = new_tab, nonsense, find_next, toggle_float:My_Tool, close_pane\n",
            fallback: .builtIn)
        #expect(config.favoriteCommands == [.newTab, .closePane])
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

        #expect(await save(.closePane, isFavorite: true, in: root).isEmpty)

        #expect(GeneralConfig.current.favoriteCommands == [.closeTab, .toggleToolFloat("gone"), .closePane])
    }

    @Test func adding_goesLast_andRemoving_keepsTheOrder() {
        let start: [KeyInterceptor.ReservedChord] = [.reloadConfig, .selectWorkspace(9), Self.lazygit]

        #expect(FavoriteCommands.setting(.newTab, isFavorite: true, in: start) == start + [.newTab])
        #expect(FavoriteCommands.setting(Self.lazygit, isFavorite: true, in: start) == start)
        #expect(
            FavoriteCommands.setting(.reloadConfig, isFavorite: false, in: start) == [
                .selectWorkspace(9), Self.lazygit,
            ])
    }

    @Test func theWrittenLine_readsBackAsTheSameList() {
        let favorites: [KeyInterceptor.ReservedChord] = [.newWebPane(.newTab), Self.lazygit, .selectTab(3)]
        let line = "\(FavoriteCommands.key) = \(FavoriteCommands.configValue(favorites))"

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
        #expect(chords.contains(.toggleToolFloat("my-probe")))
        for chord in chords {
            let line = "\(FavoriteCommands.key) = \(chord.actionToken)"
            #expect(
                GeneralConfigParser.parse(line, fallback: .builtIn).favoriteCommands == [chord],
                "\(chord.actionToken)")
        }
    }

    @Test func renaming_takesTheOldPlace_andDropsARepeat() {
        let start: [KeyInterceptor.ReservedChord] = [.toggleToolFloat("git"), .newTab, Self.lazygit, .closeTab]

        #expect(
            FavoriteCommands.scalars(renamingFloat: "lazygit", to: "tig", in: start)
                == [FavoriteCommands.key: "toggle_float:git, new_tab, toggle_float:tig, close_tab"])
        #expect(
            FavoriteCommands.scalars(renamingFloat: "lazygit", to: "git", in: start)
                == [FavoriteCommands.key: "new_tab, toggle_float:git, close_tab"])
    }

    @Test func savingAFloat_thatIsNoFavorite_orKeepsItsName_writesNoFavorites() {
        #expect(FavoriteCommands.scalars(renamingFloat: "btop", to: "htop", in: [Self.lazygit]).isEmpty)
        #expect(FavoriteCommands.scalars(renamingFloat: "lazygit", to: "lazygit", in: [Self.lazygit]).isEmpty)
        #expect(FavoriteCommands.scalars(renamingFloat: nil, to: "lazygit", in: [Self.lazygit]).isEmpty)
    }

    @Test func aRename_andItsFavorite_landInOneWrite() throws {
        let root = try makeRoot(
            """
            favorite-commands = new_tab, toggle_float:lazygit, close_tab
            float = title:Lazygit command:lazygit key:cmd+ctrl+p

            """)
        defer { try? FileManager.default.removeItem(at: root) }
        let favorites = ConfigLoader.loadGeneralConfig(configRoot: root).favoriteCommands

        try ConfigWriter.apply(
            scalars: FavoriteCommands.scalars(renamingFloat: "lazygit", to: "git-ui", in: favorites),
            floatUpserts: [float("Git UI")], floatRemovals: ["lazygit"], configRoot: root)

        let saved = ConfigLoader.loadGeneralConfig(configRoot: root)
        #expect(saved.floats.map(\.id) == ["git-ui"])
        #expect(saved.favoriteCommands == [.newTab, .toggleToolFloat("git-ui"), .closeTab])
    }

    @Test func quickEdits_allLand_keepHiddenFavorites_andTheLastRemovalRemovesTheLine() async throws {
        let root = try makeRoot("favorite-commands = toggle_float:gone, new_tab\nfont-size = 15\n")
        defer { try? FileManager.default.removeItem(at: root) }
        ConfigLoader.defaultRootOverrideForTesting = root
        GeneralConfig.reloadCurrent()

        FavoriteCommands.save(.closeTab, isFavorite: true) { _ in }
        FavoriteCommands.save(.closePane, isFavorite: true) { _ in }
        #expect(await save(.newTab, isFavorite: false, in: root).isEmpty)
        #expect(GeneralConfig.current.favoriteCommands == [.toggleToolFloat("gone"), .closeTab, .closePane])

        FavoriteCommands.save(.toggleToolFloat("gone"), isFavorite: false) { _ in }
        FavoriteCommands.save(.closeTab, isFavorite: false) { _ in }
        #expect(await save(.closePane, isFavorite: false, in: root).isEmpty)
        let text = try String(contentsOf: root.appendingPathComponent("config"), encoding: .utf8)
        #expect(text == "font-size = 15\n")
    }

    @Test func aFailedSave_isAToast_andChangesNothing() async throws {
        let root = try makeRoot("")
        defer { try? FileManager.default.removeItem(at: root) }
        ConfigLoader.defaultRootOverrideForTesting = root.appendingPathComponent("config")
        var config = GeneralConfig.builtIn
        config.favoriteCommands = [.newTab]
        GeneralConfig.setCurrentForTesting(config)

        let toasts = await save(.closeTab, isFavorite: true, in: root)

        #expect(toasts.map(\.title) == ["Couldn't Save Favorites"])
        #expect(GeneralConfig.current.favoriteCommands == [.newTab])
    }
}
