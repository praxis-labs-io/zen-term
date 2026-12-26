import AppKit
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

    private func changes(_ configText: String) -> [ShortcutChange] {
        let config = GeneralConfigParser.parse(configText, fallback: .builtIn)
        return MovedShortcuts.changes(for: configText, typeable: everyChord, keymap: config.keymap)
    }

    private func change(_ action: ReservedChord, in configText: String) -> ShortcutChange? {
        changes(configText).first { $0.action == action }
    }

    @Test func eachChangeShowsTheOldKeysAndTheNew() {
        #expect(changes("").count == 14)
        #expect(
            change(.prevTab, in: "")
                == ShortcutChange(
                    action: .prevTab, old: Chord(command: true, key: "["),
                    new: Chord(command: true, shift: true, key: "[")))
        #expect(change(.newWorkspace, in: "")?.new == Chord(command: true, key: "n"))
        #expect(change(.fillScreen, in: "") != nil)
        #expect(change(.fillScreen, in: "")?.new == nil)
    }

    @Test func aShortcutThatKeepingTheOldKeysTakesAwayIsListed() {
        for action in [ReservedChord.prevMachine, .nextMachine, .splitBestFit] {
            let taken = change(action, in: "")
            #expect(taken != nil)
            #expect(taken?.old == nil)
            #expect(taken?.new == Chord.displayed(action, in: KeymapDefaults.map))
        }
    }

    @Test func aShortcutTheConfigNamesIsNoChange() {
        #expect(change(.prevPane, in: "keybind = prev_pane=ctrl+h\n") == nil)
        #expect(change(.nextPane, in: "keybind = prev_pane=ctrl+h\n") != nil)
    }

    @Test func aChangeShowsNoNewKeysWhenTheConfigTookThem() {
        let config = "float = title:Dev command:run key:cmd+shift+n\n"
        #expect(change(.newWindow, in: config)?.old == Chord(command: true, key: "n"))
        #expect(change(.newWindow, in: config)?.new == nil)
    }
}
