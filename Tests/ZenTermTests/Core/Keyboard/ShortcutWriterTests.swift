import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .scopedAppConfig)
@MainActor
struct ShortcutWriterTests {
    private static let unused = Chord(command: true, shift: true, option: true, control: true, key: "y")
    private static let splitVerticalDefault = Chord(command: true, key: "d")
    private static let paletteDefault = Chord(command: true, shift: true, key: "p")

    private func config(_ text: String = "") -> GeneralConfig {
        GeneralConfigParser.parse(text, fallback: .builtIn)
    }

    @Test func bind_replacesEveryChordOfTheAction_andNothingElse() throws {
        let start = config()
        let change = try ShortcutWriter.applying(.bind(Self.unused), to: .newTab, in: start)

        var expected = KeymapOverrides(config: start)
        expected.bind(.newTab, to: [Self.unused])
        #expect(change.overrides == expected)
        #expect(change.overrides.chords(of: .newTab) == [Self.unused])
        #expect(change.displaced == nil)
    }

    @Test func bind_toAChordAnotherCommandHolds_isRefusedByName() {
        let title = CommandCatalog.title(for: .splitVertical)
        #expect(throws: ShortcutWriter.Failure(message: "⌘D is already bound to \(title).")) {
            try ShortcutWriter.applying(.bind(Self.splitVerticalDefault), to: .newTab, in: config())
        }
    }

    @Test func clear_recordsADeliberateUnbind() throws {
        let change = try ShortcutWriter.applying(.clear, to: .newTab, in: config())

        #expect(change.overrides.chords(of: .newTab).isEmpty)
        #expect(change.overrides.unbound.contains(.newTab))
        #expect(change.displaced == nil)
    }

    @Test func reset_putsTheDefaultBack_fromAnUnbind() throws {
        let change = try ShortcutWriter.applying(.reset, to: .newTab, in: config("keybind = new_tab=none\n"))

        #expect(change.overrides == KeymapOverrides(config: config()))
        #expect(change.displaced == nil)
    }

    @Test func reset_takesAnOccupiedDefault_andNamesTheCommandThatLostIt() throws {
        let swapped = config("keybind = split_vertical=cmd+shift+p\nkeybind = toggle_command_palette=cmd+d\n")

        let change = try ShortcutWriter.applying(.reset, to: .toggleCommandPalette, in: swapped)

        #expect(change.overrides.binds[Self.paletteDefault] == .toggleCommandPalette)
        #expect(change.overrides.chords(of: .splitVertical).isEmpty)
        #expect(change.displaced == .init(chord: Self.paletteDefault, owner: .splitVertical))
    }

    @Test func reset_isOfferedOnlyWhenItWouldChangeSomething() {
        #expect(!ShortcutWriter.canReset(.newTab, in: config()), "at its default")
        #expect(ShortcutWriter.canReset(.newTab, in: config("keybind = new_tab=cmd+shift+opt+ctrl+y\n")), "changed")
        #expect(ShortcutWriter.canReset(.newTab, in: config("keybind = new_tab=none\n")), "unbound")
    }

    @Test func reset_inAConflict_isOfferedOnlyWhenTheWinnerCanGiveTheChordBack() {
        #expect(
            ShortcutWriter.canReset(.toggleCommandPalette, in: config("keybind = split_vertical=cmd+shift+p\n")),
            "a keybind line took it")
        #expect(
            !ShortcutWriter.canReset(
                .scrollToSelection, in: config("float = title:lazygit command:lazygit key:cmd+j\n")),
            "a tool float's key is required, so it keeps the chord")
    }

    @Test func save_refusesAShortcutTakenSinceTheKeyPress() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let results = await withCheckedContinuation { finished in
            var first: Result<ShortcutWriter.Displacement?, ShortcutWriter.Failure>?
            ShortcutWriter.save(.bind(Self.unused), to: .newTab) { first = $0 }
            ShortcutWriter.save(.bind(Self.unused), to: .closePane) { finished.resume(returning: (first, $0)) }
        }

        #expect(results.0 == .success(nil))
        let title = CommandCatalog.title(for: .newTab)
        #expect(
            results.1 == .failure(.init(message: "\(Self.unused.displayGlyph) is already bound to \(title).")))
        #expect(GeneralConfig.current.keymap[Self.unused] == .newTab)
    }

    @Test func save_reachesTheConfigFile_andResetAllTakesItBackOut() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let cleared = await withCheckedContinuation { finished in
            ShortcutWriter.save(.clear, to: .newTab) { finished.resume(returning: $0) }
        }
        #expect(cleared == .success(nil))
        #expect(try text(in: root).contains("keybind = new_tab=none"))

        let reset = await withCheckedContinuation { finished in
            ShortcutWriter.resetAll { finished.resume(returning: $0) }
        }
        #expect(reset == .success(nil))
        #expect(try !text(in: root).contains("new_tab"))
        #expect(KeymapOverrides(config: .current) == KeymapOverrides(defaults: KeymapDefaults.map))
    }

    @Test func save_reportsAWriteThatFailed() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("file")
        try Data().write(to: file)
        ConfigLoader.defaultRootOverrideForTesting = file

        let result = await withCheckedContinuation { finished in
            ShortcutWriter.save(.clear, to: .newTab) { finished.resume(returning: $0) }
        }

        guard case .failure(let failure) = result else {
            Issue.record("the config root is a file, so the write cannot succeed")
            return
        }
        #expect(failure.message.hasPrefix("Couldn't write config: "))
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
