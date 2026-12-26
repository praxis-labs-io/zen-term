import Foundation
import ServerKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
final class MovedShortcutsTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    deinit { try? FileManager.default.removeItem(at: folder) }

    private func keepingFormer(_ text: String) throws -> (text: String, config: GeneralConfig) {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = ConfigFolder.generalConfig(in: folder)
        try text.write(to: url, atomically: true, encoding: .utf8)
        try ConfigWriter.addKeybinds(configRoot: folder, MovedShortcuts.linesKeepingFormer)
        let written = try String(contentsOf: url, encoding: .utf8)
        return (written, GeneralConfigParser.parse(written, fallback: .builtIn))
    }

    private func action(_ chord: String, in config: GeneralConfig) throws -> ReservedChord? {
        config.keymap[try #require(Chord.parse(chord))]
    }

    @Test func aConfigWithNoShortcutsGetsEveryFormerOneBackWithNoConflict() throws {
        let kept = try keepingFormer("theme = zen-ink\n")

        #expect(try action("cmd+[", in: kept.config) == .prevTab)
        #expect(try action("cmd+]", in: kept.config) == .nextTab)
        #expect(try action("cmd+shift+[", in: kept.config) == .prevPane)
        #expect(try action("cmd+shift+]", in: kept.config) == .nextPane)
        #expect(try action("cmd+opt+[", in: kept.config) == .moveTabLeft)
        #expect(try action("cmd+opt+]", in: kept.config) == .moveTabRight)
        #expect(KeybindConflict.all(in: kept.config) == [])
        #expect(kept.text.hasPrefix("theme = zen-ink\n"))
    }

    @Test func shortcutsTheConfigNamesStayAsTheyAre() throws {
        let brackets = """
            keybind = prev_pane=cmd+[
            keybind = next_pane=cmd+]
            keybind = prev_tab=cmd+shift+[
            keybind = next_tab=none  # mine
            """
        let kept = try keepingFormer(brackets + "\n")

        #expect(kept.text.hasPrefix(brackets))
        #expect(try action("cmd+[", in: kept.config) == .prevPane)
        #expect(try action("cmd+shift+[", in: kept.config) == .prevTab)
        #expect(kept.config.unboundActions.contains(.nextTab))
        #expect(try action("cmd+opt+[", in: kept.config) == .moveTabLeft)
    }

    @Test func aFormerChordHeldByAFloatOrAnotherActionIsNotTaken() throws {
        let kept = try keepingFormer(
            "float = title:Dev command:run key:cmd+[\nkeybind = clear_screen=cmd+shift+]\n")

        #expect(try action("cmd+[", in: kept.config) == .toggleToolFloat("dev"))
        #expect(try action("cmd+shift+]", in: kept.config) == .clearScreen)
        #expect(try action("cmd+]", in: kept.config) == .nextTab)
    }

    @Test func keepingTwiceAddsNothingMore() throws {
        let once = try keepingFormer("")
        #expect(MovedShortcuts.linesKeepingFormer(in: once.text).isEmpty)
        #expect(!RetiredSettingNotice.Setting.movedShortcuts.isHeld(once.text))
    }
}
