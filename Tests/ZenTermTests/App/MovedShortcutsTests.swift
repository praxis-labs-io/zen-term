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

    private let everyChord = MovedShortcuts.typeableChords(canType: { _ in true })

    private func keepingFormer(_ text: String) throws -> (text: String, config: GeneralConfig) {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = ConfigFolder.generalConfig(in: folder)
        try text.write(to: url, atomically: true, encoding: .utf8)
        try ConfigWriter.addKeybinds(configRoot: folder) { [everyChord] in
            MovedShortcuts.linesKeepingFormer(in: $0, typeable: everyChord)
        }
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
        #expect(try action("cmd+n", in: kept.config) == .newWindow)
        #expect(try action("cmd+ctrl+t", in: kept.config) == .newWorkspace)
        #expect(try action("cmd+enter", in: kept.config) == .fillScreen)
        #expect(try action("cmd+shift+n", in: kept.config) == .dismissToast)
        #expect(try action("cmd+shift+opt+n", in: kept.config) == .dismissAllToasts)
        #expect(kept.config.unboundActions.contains(.splitBestFit))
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
        #expect(MovedShortcuts.linesKeepingFormer(in: once.text, typeable: everyChord).isEmpty)
        #expect(!RetiredSettingNotice.Setting.movedShortcuts.isHeld(once.text))
    }

    @Test func aFormerChordTheKeyboardCannotTypeIsNotOffered() {
        let none = MovedShortcuts.typeableChords(canType: { _ in false })
        #expect(MovedShortcuts.linesKeepingFormer(in: "", typeable: none).isEmpty)

        let unshifted = MovedShortcuts.typeableChords(canType: { !$0.shift })
        let actions = MovedShortcuts.linesKeepingFormer(in: "", typeable: unshifted).compactMap { line in
            if case .bind(_, let action) = line { return action } else { return nil }
        }
        #expect(
            actions == [
                .prevTab, .nextTab, .moveTabLeft, .moveTabRight, .newWorkspace, .newWindow, .fillScreen,
            ])
    }

    private func message(_ configText: String) -> [String] {
        let config = GeneralConfigParser.parse(configText, fallback: .builtIn)
        return MovedShortcuts.message(for: configText, typeable: everyChord, keymap: config.keymap)
            .split(separator: "\n").map(String.init)
    }

    @Test func theMessageSaysWhatMovedTabsBefore() {
        #expect(
            message("") == [
                "⌘[ and ⌘] now switch panes.", "⌘⇧[ and ⌘⇧] now switch tabs.",
                "⌘⌥[ and ⌘⌥] now switch machines.", "They used to move tabs.",
                "⌘N now opens a workspace.", "⌘⇧N now opens a window.", "⌘⏎ now splits a pane.",
                "⌘⇧. now dismisses a notice.",
            ])
    }

    @Test func theMessageLeavesOutShortcutsTheConfigNames() {
        let panesNamed = message("keybind = prev_pane=ctrl+h\nkeybind = next_pane=ctrl+l\n")
        #expect(panesNamed.first == "⌘⇧[ and ⌘⇧] now switch tabs.")
        #expect(!panesNamed.contains { $0.contains("panes") })
    }

    @Test func theMessageReadsTheLiveShortcut() {
        let floatHoldsOne = message("float = title:Dev command:run key:cmd+[\n")
        #expect(floatHoldsOne.first == "⌘] now switches panes.")

        let machinesMoved = message("keybind = prev_machine=ctrl+1\nkeybind = next_machine=ctrl+2\n")
        #expect(machinesMoved.contains("No shortcut moves tabs now."))

        let returnTaken = message("keybind = toggle_focus_mode=cmd+enter\n")
        #expect(!returnTaken.contains { $0.contains("⌘⏎") || $0.contains("fills the screen") })
        let splitMoved = message("keybind = split_best_fit=ctrl+1\n")
        #expect(splitMoved.contains("No shortcut fills the screen now."))
    }
}
