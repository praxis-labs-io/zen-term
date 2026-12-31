import XCTest
import ZenTermCore

@testable import ZenTerm

final class ConfiguredKeymapTests: XCTestCase {
    private func float(id: String, title: String? = nil, key: String) -> ToolFloat {
        ToolFloat(
            id: id, order: 0, title: title ?? id, icon: "square.on.square", command: "run", dir: nil,
            widthFraction: 0.85, heightFraction: 0.85, requiresGitRepo: false,
            persist: .ephemeral, toggle: KeyChord.parse(key)!)
    }

    func test_floatHiddenFromToolbar_stillBindsItsChord() {
        var spec = float(id: "dev", key: "cmd+shift+j")
        spec.showsInToolbar = false
        let map = ConfiguredKeymap(floats: [spec], keybinds: []).map
        XCTAssertEqual(map[KeyChord.parse("cmd+shift+j")!], .toggleFloat("dev"))
    }

    func test_unbindingScratch_isHonored() {
        let assembled = ConfiguredKeymap(
            floats: [], keybinds: [.unbind(.toggleFloat("scratch"))])

        XCTAssertNil(assembled.map[KeyChord(command: true, key: ";")])
        XCTAssertEqual(assembled.unbound, [.toggleFloat("scratch")])
        XCTAssertEqual(assembled.diagnostics, [], "a config written on purpose says nothing")
    }

    func test_userFloatTakingScratchsChord_reportsItAgainstScratch() {
        let assembled = ConfiguredKeymap(
            floats: [float(id: "x", key: "cmd+;")], keybinds: [])

        XCTAssertEqual(assembled.map[KeyChord(command: true, key: ";")], .toggleFloat("x"))
        XCTAssertEqual(assembled.diagnostics.count, 1)
        XCTAssertEqual(assembled.diagnostics.first?.scope, .keybind(.toggleFloat("scratch")))
    }

    func test_unbindLine_leavesTheActionChordless_andSaysNothing() {
        let assembled = ConfiguredKeymap(
            floats: [float(id: "x", key: "cmd+j")], keybinds: [.unbind(.command(.scrollToSelection))])

        XCTAssertEqual(assembled.map[KeyChord(command: true, key: "j")], .toggleFloat("x"))
        XCTAssertFalse(assembled.map.values.contains(.command(.scrollToSelection)))
        XCTAssertEqual(assembled.diagnostics, [], "an unbind the user asked for is not a problem")
        XCTAssertEqual(assembled.unbound, [.command(.scrollToSelection)])
    }

    func test_theSameCollisionWithoutTheLine_stillRecordsTheFact() {
        let assembled = ConfiguredKeymap(floats: [float(id: "x", key: "cmd+j")], keybinds: [])

        XCTAssertEqual(assembled.diagnostics.map(\.scope), [.keybind(.command(.scrollToSelection))])
        XCTAssertEqual(assembled.unbound, [], "a displacement is not an intentional unbind")
    }

    func test_floatStealingActionsOnlyChord_reportsDiagnostic() {
        let assembled = ConfiguredKeymap(floats: [float(id: "x", key: "cmd+t")], keybinds: [])
        XCTAssertEqual(assembled.map[KeyChord(command: true, key: "t")], .toggleFloat("x"))
        XCTAssertFalse(assembled.map.values.contains(.command(.newTab)))
        XCTAssertEqual(assembled.diagnostics.count, 1)
        XCTAssertEqual(assembled.diagnostics.first?.scope, .keybind(.command(.newTab)))
        XCTAssertTrue(
            assembled.diagnostics.first!.message.contains("toggle_float:x"), assembled.diagnostics.first!.message)
        XCTAssertTrue(assembled.diagnostics.first!.message.contains("⌘T"), assembled.diagnostics.first!.message)
    }

    func test_diagnostic_namesTheActionThatActuallyHoldsTheChord() {
        let assembled = ConfiguredKeymap(
            floats: [],
            keybinds: [
                KeybindLine.parse("toggle_zoom=cmd+d")!,
                KeybindLine.parse("new_window=cmd+d")!,
            ])
        XCTAssertEqual(assembled.map[KeyChord(command: true, key: "d")], .command(.newWindow))
        let message = assembled.diagnostics.first { $0.scope == .keybind(.command(.splitVertical)) }?.message
        XCTAssertEqual(message, "⌘D goes to new_window.")
    }

    func test_cleanConfig_reportsNoDiagnostics() {
        XCTAssertEqual(ConfiguredKeymap(floats: [], keybinds: []).diagnostics, [])
    }

    private func usLayout(_ chord: KeyChord) -> Bool {
        let shiftedOnly: Set<String> = ["~", "!", "@", "#", "$", "%", "^", "&", "*", "(", ")", "_", "+", "|"]
        if !chord.modifiers.shift, shiftedOnly.contains(chord.key) { return false }
        return true
    }

    func test_bindThatCantBeTyped_isIgnoredAndLeavesTheDefaultAlone() {
        let user = KeybindLine.parse("split_vertical=cmd+|")!
        let assembled = ConfiguredKeymap(floats: [], keybinds: [user], canType: usLayout)

        XCTAssertEqual(
            assembled.map[KeyChord(command: true, key: "d")], .command(.splitVertical),
            "an unusable line must not cost the action its default")
        XCTAssertNil(assembled.map[KeyChord(command: true, key: "|")], "and the dead chord isn't bound")
        XCTAssertEqual(assembled.diagnostics.count, 1)
        let diagnostic = assembled.diagnostics[0]
        XCTAssertEqual(diagnostic.scope, .keybind(.command(.splitVertical)))
        XCTAssertTrue(diagnostic.headline.contains("Unusable"), diagnostic.headline)
        XCTAssertTrue(diagnostic.message.contains("split_vertical=cmd+|"), diagnostic.message)
    }

    func test_sameBindOnALayoutThatCanTypeIt_isBoundWithNoComplaint() {
        let user = KeybindLine.parse("split_vertical=cmd+_")!
        let azerty: @MainActor (KeyChord) -> Bool = { _ in true }
        let assembled = ConfiguredKeymap(floats: [], keybinds: [user], canType: azerty)

        XCTAssertEqual(assembled.map[KeyChord(command: true, key: "_")], .command(.splitVertical))
        XCTAssertEqual(assembled.diagnostics, [])
    }

    func test_diagnostics_areConflictsThenUntypeableThenTheMenus() {
        let menu: Set<KeyChord> = [KeyChord(command: true, key: "q"), KeyChord(command: true, key: "h")]
        let lines = ["new_tab=cmd+q", "split_vertical=cmd+|", "toggle_zoom=cmd+w"].compactMap(KeybindLine.parse)
        let assembled = ConfiguredKeymap(
            floats: [float(id: "notes", key: "cmd+h"), float(id: "x", key: "cmd+j")], keybinds: lines,
            canType: usLayout, protected: { menu }, menuOwner: { "the \($0.displayGlyph) item" })

        XCTAssertEqual(
            assembled.diagnostics,
            [
                ConfigDiagnostic(
                    scope: .keybind(.command(.scrollToSelection)),
                    problem: .chordTaken(KeyChord(command: true, key: "j"), by: .toggleFloat("x"))),
                ConfigDiagnostic(
                    scope: .keybind(.command(.closePane)),
                    problem: .chordTaken(KeyChord(command: true, key: "w"), by: .command(.toggleFocusMode))),
                ConfigDiagnostic(
                    scope: .keybind(.command(.splitVertical)),
                    problem: .unusableBind(KeyChord(command: true, key: "|"))),
                ConfigDiagnostic(
                    scope: .keybind(.command(.newTab)),
                    problem: .menuBind(KeyChord(command: true, key: "q"), menuItem: "the ⌘Q item")),
                ConfigDiagnostic(
                    scope: .toolFloatField(id: "notes", label: "notes"),
                    problem: .floatMenuKey(KeyChord(command: true, key: "h"), menuItem: "the ⌘H item")),
            ])
    }

    func test_floatsThatShareAnID_areEachReportedByTheirOwnTitle() {
        let menu: Set<KeyChord> = [KeyChord(command: true, key: "q"), KeyChord(command: true, key: "h")]
        let assembled = ConfiguredKeymap(
            floats: [
                float(id: "notes", title: "Notes", key: "cmd+q"), float(id: "notes", title: "notes", key: "cmd+h"),
            ],
            keybinds: [], canType: { _ in true }, protected: { menu }, menuOwner: { _ in nil })

        XCTAssertEqual(assembled.diagnostics.map(\.headline), ["Notes", "notes"])
    }
}
