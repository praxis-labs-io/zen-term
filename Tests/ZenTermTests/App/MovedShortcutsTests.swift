import AppKit
import ServerKit
import Testing
import ZenTermCore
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

    private func action(_ chord: String, in config: GeneralConfig) throws -> KeyAction? {
        config.keymap[try #require(KeyChord.parse(chord))]
    }

    @Test func aConfigWithNoShortcutsGetsEveryFormerOneBackWithNoConflict() throws {
        let kept = try keepingFormer("theme = zen-ink\n")

        #expect(try action("cmd+[", in: kept.config) == .command(.prevTab))
        #expect(try action("cmd+]", in: kept.config) == .command(.nextTab))
        #expect(try action("cmd+shift+[", in: kept.config) == .command(.prevPane))
        #expect(try action("cmd+shift+]", in: kept.config) == .command(.nextPane))
        #expect(try action("cmd+opt+[", in: kept.config) == .command(.moveTabLeft))
        #expect(try action("cmd+opt+]", in: kept.config) == .command(.moveTabRight))
        #expect(try action("cmd+n", in: kept.config) == .command(.newWindow))
        #expect(try action("cmd+ctrl+t", in: kept.config) == .command(.newWorkspace))
        #expect(try action("cmd+enter", in: kept.config) == .command(.fillScreen))
        #expect(try action("cmd+shift+n", in: kept.config) == .command(.dismissToast))
        #expect(try action("cmd+shift+opt+n", in: kept.config) == .command(.dismissAllToasts))
        #expect(kept.config.unboundActions.contains(.command(.splitBestFit)))
        #expect(KeymapConflict.all(in: kept.config) == [])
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
        #expect(try action("cmd+[", in: kept.config) == .command(.prevPane))
        #expect(try action("cmd+shift+[", in: kept.config) == .command(.prevTab))
        #expect(kept.config.unboundActions.contains(.command(.nextTab)))
        #expect(try action("cmd+opt+[", in: kept.config) == .command(.moveTabLeft))
    }

    @Test func aFormerChordHeldByAFloatOrAnotherActionIsNotTaken() throws {
        let kept = try keepingFormer(
            "float = title:Dev command:run key:cmd+[\nkeybind = clear_screen=cmd+shift+]\n")

        #expect(try action("cmd+[", in: kept.config) == .toggleFloat("dev"))
        #expect(try action("cmd+shift+]", in: kept.config) == .command(.clearScreen))
        #expect(try action("cmd+]", in: kept.config) == .command(.nextTab))
    }

    @Test func keepingTwiceAddsNothingMore() throws {
        let once = try keepingFormer("")
        #expect(MovedShortcuts.linesKeepingFormer(in: once.text, typeable: everyChord).isEmpty)
        #expect(!RetiredSettingNotice.Setting.movedShortcuts.isHeld(once.text))
    }

    @Test func aFormerChordTheKeyboardCannotTypeIsNotOffered() {
        let none = MovedShortcuts.typeableChords(canType: { _ in false })
        #expect(MovedShortcuts.linesKeepingFormer(in: "", typeable: none).isEmpty)

        let unshifted = MovedShortcuts.typeableChords(canType: { !$0.modifiers.shift })
        let actions = MovedShortcuts.linesKeepingFormer(in: "", typeable: unshifted).compactMap { line in
            if case .bind(let action, _) = line { return action } else { return nil }
        }
        #expect(
            actions == [
                .command(.prevTab), .command(.nextTab), .command(.moveTabLeft), .command(.moveTabRight),
                .command(.newWorkspace), .command(.newWindow), .command(.fillScreen),
            ])
    }

    private func changes(_ configText: String) -> [ShortcutChange] {
        let config = GeneralConfigParser.parse(configText, fallback: .builtIn)
        return MovedShortcuts.changes(for: configText, typeable: everyChord, keymap: config.keymap)
    }

    private func change(_ action: KeyAction, in configText: String) -> ShortcutChange? {
        changes(configText).first { $0.action == action }
    }

    @Test func eachChangeShowsTheOldKeysAndTheNew() {
        #expect(changes("").count == 14)
        #expect(
            change(.command(.prevTab), in: "")
                == ShortcutChange(
                    action: .command(.prevTab), old: KeyChord(command: true, key: "["),
                    new: KeyChord(command: true, shift: true, key: "[")))
        #expect(change(.command(.newWorkspace), in: "")?.new == KeyChord(command: true, key: "n"))
        #expect(change(.command(.fillScreen), in: "") != nil)
        #expect(change(.command(.fillScreen), in: "")?.new == nil)
    }

    @Test func aShortcutThatKeepingTheOldKeysTakesAwayIsListed() {
        for action in [KeyAction.command(.prevMachine), .command(.nextMachine), .command(.splitBestFit)] {
            let taken = change(action, in: "")
            #expect(taken != nil)
            #expect(taken?.old == nil)
            #expect(taken?.new == DefaultShortcuts.map.chords(of: action).first)
        }
    }

    @Test func aShortcutTheConfigNamesIsNoChange() {
        #expect(change(.command(.prevPane), in: "keybind = prev_pane=ctrl+h\n") == nil)
        #expect(change(.command(.nextPane), in: "keybind = prev_pane=ctrl+h\n") != nil)
    }

    @Test func aChangeShowsNoNewKeysWhenTheConfigTookThem() {
        let config = "float = title:Dev command:run key:cmd+shift+n\n"
        #expect(change(.command(.newWindow), in: config)?.old == KeyChord(command: true, key: "n"))
        #expect(change(.command(.newWindow), in: config)?.new == nil)
    }
}
