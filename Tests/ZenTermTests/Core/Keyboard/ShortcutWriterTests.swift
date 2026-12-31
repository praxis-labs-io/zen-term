import Foundation
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .scopedAppConfig)
@MainActor
struct ShortcutWriterTests {
    private static let unused = KeyChord(command: true, shift: true, option: true, control: true, key: "y")
    private static let splitVerticalDefault = KeyChord(command: true, key: "d")
    private static let paletteDefault = KeyChord(command: true, shift: true, key: "p")

    private func config(_ text: String = "") -> GeneralConfig {
        GeneralConfigParser.parse(text, fallback: .builtIn)
    }

    @Test func bind_replacesEveryChordOfTheAction_andNothingElse() throws {
        let start = config()
        let change = try ShortcutWriter.applying(.bind(Self.unused), to: .command(.newTab), in: start)

        var expected = KeymapOverrides(config: start)
        expected = expected.binding(action: .command(.newTab), chords: [Self.unused])
        #expect(change.overrides == expected)
        #expect(change.overrides.binds.chords(of: .command(.newTab)) == [Self.unused])
        #expect(change.displaced == nil)
    }

    @Test func bind_toAChordAnotherCommandHolds_isRefusedByName() {
        let title = CommandCatalog.title(for: .command(.splitVertical))
        #expect(throws: ShortcutWriter.Failure(message: "⌘D is already bound to \(title).")) {
            try ShortcutWriter.applying(.bind(Self.splitVerticalDefault), to: .command(.newTab), in: config())
        }
    }

    @Test func take_movesTheChordAndUnbindsItsPreviousOwner() throws {
        let change = try ShortcutWriter.applying(
            .take(Self.splitVerticalDefault, from: .command(.splitVertical)), to: .command(.newTab), in: config())

        #expect(change.overrides.binds[Self.splitVerticalDefault] == .command(.newTab))
        #expect(change.overrides.binds.chords(of: .command(.splitVertical)).isEmpty)
        #expect(change.overrides.unbound.contains(.command(.splitVertical)))
        #expect(change.displaced == .init(chord: Self.splitVerticalDefault, owner: .command(.splitVertical)))
    }

    @Test func take_doesNotUnbindAStaleOwner_whenTheChordIsNowFreeOrOwnedByTheTarget() throws {
        let free = config("keybind = split_vertical=cmd+shift+p\n")
        let freeChange = try ShortcutWriter.applying(
            .take(Self.splitVerticalDefault, from: .command(.splitVertical)), to: .command(.newTab), in: free)
        #expect(freeChange.overrides.binds.chords(of: .command(.splitVertical)) == [Self.paletteDefault])
        #expect(freeChange.displaced == nil)

        let target = config("keybind = split_vertical=cmd+shift+p\nkeybind = new_tab=cmd+d\n")
        let targetChange = try ShortcutWriter.applying(
            .take(Self.splitVerticalDefault, from: .command(.splitVertical)), to: .command(.newTab), in: target)
        #expect(targetChange.overrides.binds.chords(of: .command(.splitVertical)) == [Self.paletteDefault])
        #expect(targetChange.displaced == nil)
    }

    @Test func take_preservesThePreviousOwnersOtherShortcuts() throws {
        let start = config("keybind = split_vertical=cmd+d\nkeybind = split_vertical=cmd+shift+p\n")
        let change = try ShortcutWriter.applying(
            .take(Self.splitVerticalDefault, from: .command(.splitVertical)), to: .command(.newTab), in: start)
        #expect(change.overrides.binds[Self.splitVerticalDefault] == .command(.newTab))
        #expect(change.overrides.binds.chords(of: .command(.splitVertical)) == [Self.paletteDefault])
        #expect(change.displaced == .init(chord: Self.splitVerticalDefault, owner: .command(.splitVertical)))
    }

    @Test func clear_recordsADeliberateUnbind() throws {
        let change = try ShortcutWriter.applying(.clear, to: .command(.newTab), in: config())

        #expect(change.overrides.binds.chords(of: .command(.newTab)).isEmpty)
        #expect(change.overrides.unbound.contains(.command(.newTab)))
        #expect(change.displaced == nil)
    }

    @Test func reset_putsTheDefaultBack_fromAnUnbind() throws {
        let change = try ShortcutWriter.applying(.reset, to: .command(.newTab), in: config("keybind = new_tab=none\n"))

        #expect(change.overrides == KeymapOverrides(config: config()))
        #expect(change.displaced == nil)
    }

    @Test func reset_takesAnOccupiedDefault_andNamesTheCommandThatLostIt() throws {
        let swapped = config("keybind = split_vertical=cmd+shift+p\nkeybind = toggle_command_palette=cmd+d\n")

        let change = try ShortcutWriter.applying(.reset, to: .command(.toggleCommandPalette), in: swapped)

        #expect(change.overrides.binds[Self.paletteDefault] == .command(.toggleCommandPalette))
        #expect(change.overrides.binds.chords(of: .command(.splitVertical)).isEmpty)
        #expect(change.displaced == .init(chord: Self.paletteDefault, owner: .command(.splitVertical)))
    }

    @Test func reset_isOfferedOnlyWhenItWouldChangeSomething() {
        #expect(!ShortcutWriter.canReset(.command(.newTab), in: config()), "at its default")
        #expect(
            ShortcutWriter.canReset(.command(.newTab), in: config("keybind = new_tab=cmd+shift+opt+ctrl+y\n")),
            "changed")
        #expect(ShortcutWriter.canReset(.command(.newTab), in: config("keybind = new_tab=none\n")), "unbound")
    }

    @Test func reset_inAConflict_isOfferedOnlyWhenTheWinnerCanGiveTheChordBack() {
        #expect(
            ShortcutWriter.canReset(
                .command(.toggleCommandPalette), in: config("keybind = split_vertical=cmd+shift+p\n")),
            "a keybind line took it")
        #expect(
            !ShortcutWriter.canReset(
                .command(.scrollToSelection), in: config("float = title:lazygit command:lazygit key:cmd+j\n")),
            "a tool float's key is required, so it keeps the chord")
    }

    @Test func save_refusesAShortcutTakenSinceTheKeyPress() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let results = await withCheckedContinuation { finished in
            var first: Result<ShortcutWriter.Displacement?, ShortcutWriter.Failure>?
            ShortcutWriter.save(.bind(Self.unused), to: .command(.newTab)) { first = $0 }
            ShortcutWriter.save(.bind(Self.unused), to: .command(.closePane)) {
                finished.resume(returning: (first, $0))
            }
        }

        #expect(results.0 == .success(nil))
        let title = CommandCatalog.title(for: .command(.newTab))
        #expect(
            results.1 == .failure(.init(message: "\(Self.unused.displayGlyph) is already bound to \(title).")))
        #expect(GeneralConfig.current.keymap[Self.unused] == .command(.newTab))
    }

    @Test func save_reachesTheConfigFile_andResetAllTakesItBackOut() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let cleared = await withCheckedContinuation { finished in
            ShortcutWriter.save(.clear, to: .command(.newTab)) { finished.resume(returning: $0) }
        }
        #expect(cleared == .success(nil))
        #expect(try text(in: root).contains("keybind = new_tab=none"))

        let reset = await withCheckedContinuation { finished in
            ShortcutWriter.resetAll { finished.resume(returning: $0) }
        }
        #expect(reset == .success(nil))
        #expect(try !text(in: root).contains("new_tab"))
        #expect(KeymapOverrides(config: .current) == keymapOverrides(keymap: DefaultShortcuts.map, unbound: []))
    }

    @Test func save_aFailedTake_changesNeitherCommand() async throws {
        let root = try makeRoot(config: "keybind = split_vertical=cmd+d\n")
        defer { try? FileManager.default.removeItem(at: root) }
        let before = GeneralConfig.current.keymap
        let file = root.appendingPathComponent("file")
        try Data().write(to: file)
        ConfigLoader.defaultRootOverrideForTesting = file

        let result = await withCheckedContinuation { finished in
            ShortcutWriter.save(.take(Self.splitVerticalDefault, from: .command(.splitVertical)), to: .command(.newTab))
            {
                finished.resume(returning: $0)
            }
        }

        guard case .failure(let failure) = result else {
            Issue.record("the config root is a file, so the write cannot succeed")
            return
        }
        #expect(failure.message.hasPrefix("Couldn't write config: "))
        #expect(GeneralConfig.current.keymap == before)
    }

    @Test func reset_toADefaultAToolFloatHolds_isRefusedByName() {
        let held = config(
            "float = title:lazygit command:lazygit key:cmd+j\nkeybind = scroll_to_selection=cmd+shift+opt+ctrl+y\n")
        #expect(throws: ShortcutWriter.Failure(message: "⌘J is already bound to lazygit.")) {
            try ShortcutWriter.applying(.reset, to: .command(.scrollToSelection), in: held)
        }
        let beaten = config(
            "float = title:lazygit command:lazygit key:cmd+j\nkeybind = new_tab=cmd+j\n"
                + "keybind = scroll_to_selection=cmd+shift+opt+ctrl+y\n")
        #expect(beaten.keymap[KeyChord(command: true, key: "j")] == .command(.newTab))
        #expect(
            throws: ShortcutWriter.Failure(message: "⌘J is already bound to lazygit."),
            "the reset frees it for the float"
        ) {
            try ShortcutWriter.applying(.reset, to: .command(.scrollToSelection), in: beaten)
        }
    }

    @Test func reset_toTwoDefaultsToolFloatsHold_isAlwaysRefusedByTheSameOne() {
        let held = config(
            "float = order:1 title:b command:b key:cmd+shift+=\nfloat = order:2 title:a command:a key:cmd+=\n"
                + "keybind = increase_font_size=cmd+shift+opt+ctrl+y\n")
        #expect(throws: ShortcutWriter.Failure(message: "⌘= is already bound to a.")) {
            try ShortcutWriter.applying(.reset, to: .command(.increaseFontSize), in: held)
        }
    }

    @Test func reset_leavesACommandTheDefaultAToolFloatWouldTake() throws {
        let start = config(
            "float = title:lazygit command:lazygit key:cmd+=\nkeybind = new_tab=cmd+=\n"
                + "keybind = increase_font_size=cmd+shift+opt+ctrl+y\n")
        let equals = KeyChord(command: true, key: "=")
        let change = try ShortcutWriter.applying(.reset, to: .command(.increaseFontSize), in: start)

        #expect(change.overrides.binds[equals] == .command(.newTab))
        #expect(
            change.overrides.binds.chords(of: .command(.increaseFontSize)) == [
                KeyChord(command: true, shift: true, key: "=")
            ])
        #expect(change.displaced == nil)
    }

    @Test func bind_toAKeyTheLoadIgnores_isRefused() {
        let functionKey = KeyChord(command: true, key: "\u{F704}")
        #expect(throws: ShortcutWriter.Failure(message: "This key can't be a shortcut.")) {
            try ShortcutWriter.applying(.bind(functionKey), to: .command(.newTab), in: config())
        }
    }

    @Test func aToolFloat_hasNoRemoveOrReset_andScratchHasBoth() {
        let floats = config("float = title:lazygit command:lazygit key:cmd+shift+opt+ctrl+y\n")
        #expect(!ShortcutWriter.canRemove(.toggleFloat("lazygit")))
        #expect(!ShortcutWriter.canReset(.toggleFloat("lazygit"), in: floats))
        let beaten = config(
            "float = title:lazygit command:lazygit key:cmd+shift+opt+ctrl+y\nkeybind = new_tab=cmd+shift+opt+ctrl+y\n")
        #expect(KeymapConflict.all(in: beaten).map(\.displaced) == [.toggleFloat("lazygit")])
        #expect(!ShortcutWriter.canReset(.toggleFloat("lazygit"), in: beaten))
        #expect(ShortcutWriter.canRemove(.toggleFloat(ToolFloat.scratch.id)))
        #expect(
            ShortcutWriter.canReset(
                .toggleFloat(ToolFloat.scratch.id), in: config("keybind = toggle_float:scratch=none\n")))
    }

    @Test(arguments: [ShortcutWriter.Edit.clear, .reset])
    func aToolFloat_refusesToLoseItsShortcut(_ edit: ShortcutWriter.Edit) {
        let floats = config("float = title:lazygit command:lazygit key:cmd+shift+opt+ctrl+y\n")
        #expect(throws: ShortcutWriter.Failure(message: "A tool float needs a shortcut.")) {
            try ShortcutWriter.floatChord(for: edit, of: "lazygit", in: floats)
        }
    }

    @Test func aToolFloat_refusesAShortcutAnotherCommandHolds() {
        let floats = config("float = title:lazygit command:lazygit key:cmd+shift+opt+ctrl+y\n")
        let title = CommandCatalog.title(for: .command(.splitVertical))
        #expect(throws: ShortcutWriter.Failure(message: "⌘D is already bound to \(title).")) {
            try ShortcutWriter.floatChord(for: .bind(Self.splitVerticalDefault), of: "lazygit", in: floats)
        }
    }

    @Test func save_onAToolFloat_changesOnlyItsKey() async throws {
        let before = """
            font-size = 15
            float = title:my-tool key:cmd+shift+opt+ctrl+i command:shadowed
            float = order:1 title:"My Tool" key:cmd+shift+opt+ctrl+u icon:hammer command:""$TOOL" "my tool"" made-up:1 width:0.5 git:true toolbar:false  # mine
            float = order:2 title:other key:cmd+shift+opt+ctrl+o command:true
            keybind = new_tab=none

            """
        let root = try makeRoot(config: before)
        defer { try? FileManager.default.removeItem(at: root) }

        let result = await save(.bind(Self.unused), to: .toggleFloat("my-tool"))

        #expect(result == .success(nil))
        #expect(try text(in: root) == before.replacingOccurrences(of: "ctrl+u", with: "ctrl+y"))
        #expect(GeneralConfig.current.keymap[Self.unused] == .toggleFloat("my-tool"))
    }

    @Test func save_onAToolFloatThatIsGone_fails_andNeverAddsItBack() async throws {
        let before = "font-size = 15\n"
        let root = try makeRoot(config: before)
        defer { try? FileManager.default.removeItem(at: root) }

        let result = await save(.bind(Self.unused), to: .toggleFloat("gone"))

        #expect(result == .failure(.init(message: "This tool float is no longer in the config.")))
        #expect(try text(in: root) == before)
    }

    @Test func save_onAToolFloatGoneFromTheFileAlone_fails() async throws {
        let root = try makeRoot(config: "float = title:lazygit command:lazygit key:cmd+shift+opt+ctrl+u\n")
        defer { try? FileManager.default.removeItem(at: root) }
        let edited = "font-size = 15"
        try edited.write(to: root.appendingPathComponent("config"), atomically: true, encoding: .utf8)

        let result = await save(.bind(Self.unused), to: .toggleFloat("lazygit"))

        #expect(result == .failure(.init(message: "This tool float is no longer in the config.")))
        #expect(try text(in: root) == edited)
    }

    @Test func everyPaletteCommand_savesAShortcutTheConfigReadsBack() throws {
        for command in CommandCatalog.commands(tabCount: 9, workspaceCount: 9, agentsWorking: true) {
            let action = try #require(command.chord)
            let line = "keybind = \(action.token())=\(Self.unused.configToken)\n"
            #expect(config(line).keymap[Self.unused] == action, "\(command.title)")
        }
    }

    private func save(
        _ edit: ShortcutWriter.Edit, to action: KeyAction
    ) async -> Result<ShortcutWriter.Displacement?, ShortcutWriter.Failure> {
        await withCheckedContinuation { finished in
            ShortcutWriter.save(edit, to: action) { finished.resume(returning: $0) }
        }
    }

    private func makeRoot(config text: String) throws -> URL {
        let root = try makeRoot()
        try text.write(to: root.appendingPathComponent("config"), atomically: true, encoding: .utf8)
        AppConfig.reload()
        return root
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-shortcut-writer-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        ConfigLoader.defaultRootOverrideForTesting = root
        return root
    }

    private func text(in root: URL) throws -> String {
        try String(contentsOf: root.appendingPathComponent("config"), encoding: .utf8)
    }
}
