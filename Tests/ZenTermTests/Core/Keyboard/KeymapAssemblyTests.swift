import XCTest
import ZenTermCore

@testable import ZenTerm

final class KeymapAssemblyTests: XCTestCase {
    private func float(id: String, key: String) -> ToolFloat {
        ToolFloat(
            id: id, order: 0, title: id, icon: "square.on.square", command: "run", dir: nil,
            widthFraction: 0.85, heightFraction: 0.85, requiresGitRepo: false,
            persist: .ephemeral, toggle: Chord.parse(key)!)
    }

    private func assemble(
        floats: [ToolFloat] = [], keybinds: [KeybindParser.Line] = []
    ) -> [Chord: KeyAction] {
        KeymapAssembler.assemble(floats: floats, keybinds: keybinds).map
    }

    func test_floatHiddenFromToolbar_stillBindsItsChord() {
        var spec = float(id: "dev", key: "cmd+shift+j")
        spec.showsInToolbar = false
        let map = assemble(floats: [spec])
        XCTAssertEqual(map[Chord.parse("cmd+shift+j")!], .toggleFloat("dev"))
    }

    func test_machineViewShortcuts_startAtOneForAll() {
        let map = assemble()
        for (index, key) in ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"].enumerated() {
            XCTAssertEqual(map[Chord(command: true, option: true, key: key)], .selectMachine(UInt8(index)))
            XCTAssertNil(map[Chord(command: true, shift: true, key: key)], "macOS screenshots use ⌘⇧3 to 5")
        }
    }

    func test_commandN_opensAWorkspace_andShiftAWindow() {
        let map = assemble()
        XCTAssertEqual(map[Chord(command: true, key: "n")], .command(.newWorkspace))
        XCTAssertEqual(map[Chord(command: true, shift: true, key: "n")], .command(.newWindow))
        XCTAssertNil(map[Chord(command: true, control: true, key: "t")])
        XCTAssertEqual(map[Chord(command: true, shift: true, key: ".")], .command(.dismissToast))
        XCTAssertEqual(map[Chord(command: true, shift: true, option: true, key: ".")], .command(.dismissAllToasts))
    }

    func test_fillScreen_shipsNoChord() {
        XCTAssertEqual(assemble().filter { $0.value == .command(.fillScreen) }, [:])
    }

    func test_defaultsPresent() {
        let map = assemble()
        XCTAssertEqual(map[Chord(command: true, key: "f")], .command(.toggleSearch))
        XCTAssertEqual(map[Chord(command: true, key: "⏎")], .command(.splitBestFit))
        XCTAssertEqual(map[Chord(command: true, control: true, key: "s")], .command(.toggleSidebar))
        XCTAssertEqual(map[Chord(command: true, key: "d")], .command(.splitVertical))
        XCTAssertEqual(map[Chord(command: true, shift: true, key: ",")], .command(.reloadConfig))
    }

    func test_theMovedChords_areOnlyAtTheirNewHomes() {
        let map = assemble()
        XCTAssertEqual(map[Chord(command: true, shift: true, key: "d")], .command(.splitHorizontal))
        XCTAssertEqual(map[Chord(command: true, key: "j")], .command(.scrollToSelection))
        XCTAssertEqual(map[Chord(command: true, shift: true, key: "⏎")], .command(.toggleFocusMode))
        XCTAssertEqual(map[Chord(command: true, key: "p")], .command(.toggleWorkspacePicker))
        XCTAssertEqual(map[Chord(command: true, shift: true, key: "p")], .command(.toggleCommandPalette))

        XCTAssertNil(map[Chord(command: true, shift: true, key: "\\")], "⌘⇧\\ retired with the split")
        XCTAssertNil(map[Chord(command: true, shift: true, key: "-")], "and so did ⌘⇧-")
        XCTAssertNil(map[Chord(command: true, shift: true, key: "f")], "⌘⇧F retired with Fill Screen")
        XCTAssertEqual(map[Chord(command: true, key: "-")], .command(.decreaseFontSize), "⌘- was never a split")
    }

    func test_paneDirectionals_areOnGhosttysArrowsAlone() {
        let map = assemble()
        XCTAssertEqual(map[Chord(command: true, option: true, key: "↑")], .command(.navUp))
        XCTAssertEqual(map[Chord(command: true, control: true, key: "←")], .command(.resizeLeft))

        XCTAssertNil(map[Chord(command: true, shift: true, key: "h")], "⌘⇧hjkl resize retired")
        XCTAssertNotEqual(map[Chord(command: true, key: "k")], .command(.navUp), "and ⌘hjkl nav with it")
    }

    func test_theScreenActions_tookTheChordsNavAndResizeGaveUp() {
        let map = assemble()
        XCTAssertEqual(map[Chord(command: true, key: "k")], .command(.clearScreen))
        XCTAssertEqual(map[Chord(command: true, key: "j")], .command(.scrollToSelection))
        XCTAssertEqual(map[Chord(command: true, shift: true, key: "j")], .command(.writeScreenFile))
    }

    func test_selectAll_shipsNoChord() {
        let map = assemble()
        XCTAssertNil(map[Chord(command: true, key: "a")], "⌘A is the Edit menu's")
        XCTAssertEqual(map.filter { $0.value == .command(.selectAll) }, [:])
    }

    func test_findStepping_holdsNoChord() {
        let map = assemble()
        XCTAssertEqual(map.filter { $0.value == .command(.searchNext) }, [:])
        XCTAssertEqual(map.filter { $0.value == .command(.searchPrevious) }, [:])
    }

    func test_commandG_isLeftFree() {
        XCTAssertNil(assemble()[Chord(command: true, key: "g")])
    }

    func test_theRemainingDuplicates_areGone() {
        let map = assemble()
        XCTAssertNil(map[Chord(control: true, key: "⇥")], "⌃⇥ tab cycling, ⌘⇧] is the default")
        XCTAssertNil(map[Chord(shift: true, control: true, key: "⇥")], "and ⌃⇧⇥")
        XCTAssertNil(map[Chord(command: true, control: true, key: "f")], "⌃⌘F is macOS's native fullscreen")
        XCTAssertNil(map[Chord(command: true, key: "/")], "⌘/ find, ⌘F is it")
        XCTAssertNil(map[Chord(command: true, option: true, key: "r")], "⌘⌥R reload, ⌘⇧, is it")
    }

    func test_everyActionShipsOneChord_exceptIncrease() {
        var counts: [KeyAction: Int] = [:]
        for action in assemble().values { counts[action, default: 0] += 1 }
        XCTAssertEqual(
            Set(counts.filter { $0.value > 1 }.map(\.key)),
            [.command(.increaseFontSize)],
            "a second default chord needs a reason at the call site, and a line in this test")
    }

    func test_bothIncreaseChords_areBound() {
        let map = assemble()
        XCTAssertEqual(map[Chord(command: true, key: "=")], .command(.increaseFontSize))
        XCTAssertEqual(map[Chord(command: true, shift: true, key: "=")], .command(.increaseFontSize))
        XCTAssertEqual(map[Chord(command: true, shift: true, key: "+")], .command(.increaseFontSize))
        XCTAssertEqual(map[Chord(command: true, key: "0")], .command(.resetFontSize))
    }

    func test_selectTab_doesNotClaimCmdZero() {
        let map = assemble()
        XCTAssertEqual(map[Chord(command: true, key: "1")], .selectTab(1))
        XCTAssertEqual(map[Chord(command: true, key: "0")], .command(.resetFontSize))
    }

    func test_workspaceChords_areTheTabChordsPlusControl() {
        let map = assemble()
        for n in UInt8(1)...9 {
            XCTAssertEqual(map[Chord(command: true, control: true, key: "\(n)")], .selectWorkspace(n))
        }
        XCTAssertEqual(map[Chord(command: true, control: true, key: "[")], .command(.prevWorkspace))
        XCTAssertEqual(map[Chord(command: true, control: true, key: "]")], .command(.nextWorkspace))
        XCTAssertEqual(map[Chord(command: true, control: true, key: "w")], .command(.closeWorkspace))
        XCTAssertEqual(map[Chord(command: true, shift: true, key: "[")], .command(.prevTab))
        XCTAssertEqual(map[Chord(command: true, option: true, key: "←")], .command(.navLeft))
    }

    func test_tabCloseChord_takesOption() {
        let map = assemble()
        XCTAssertEqual(map[Chord(command: true, option: true, key: "w")], .command(.closeTab))
    }

    func test_machineCycleChords_takeOptionBrackets() {
        let map = assemble()
        XCTAssertEqual(map[Chord(command: true, option: true, key: "[")], .command(.prevMachine))
        XCTAssertEqual(map[Chord(command: true, option: true, key: "]")], .command(.nextMachine))
    }

    func test_rebindingIncrease_freesBothDefaultChords() {
        let map = assemble(keybinds: [.bind(Chord(command: true, option: true, key: "="), .command(.increaseFontSize))])
        XCTAssertEqual(map[Chord(command: true, option: true, key: "=")], .command(.increaseFontSize))
        XCTAssertNil(map[Chord(command: true, key: "=")])
        XCTAssertNil(map[Chord(command: true, shift: true, key: "=")])
    }

    func test_theShiftedSymbolDefault_holdsOneEntryNotTwo() {
        let map = assemble()
        XCTAssertEqual(map[Chord(command: true, shift: true, key: "+")], .command(.increaseFontSize))
        XCTAssertEqual(map.filter { $0.value == .command(.increaseFontSize) }.count, 2)
    }

    func test_floatChord_overridesBuiltin() {
        let map = assemble(floats: [float(id: "x", key: "cmd+f")])
        XCTAssertEqual(map[Chord(command: true, key: "f")], .toggleFloat("x"))
    }

    func test_userKeybind_overridesFloatChord() {
        let map = assemble(
            floats: [float(id: "x", key: "cmd+shift+l")],
            keybinds: [.bind(Chord(command: true, shift: true, key: "l"), .command(.toggleFocusMode))])
        XCTAssertEqual(map[Chord(command: true, shift: true, key: "l")], .command(.toggleFocusMode))
    }

    func test_rebind_freesActionsDefaultChord() {
        let map = assemble(keybinds: [.bind(Chord(command: true, key: "y"), .command(.newTab))])
        XCTAssertEqual(map[Chord(command: true, key: "y")], .command(.newTab))
        XCTAssertNil(map[Chord(command: true, key: "t")])
    }

    func test_rebindingShiftedSymbol_landsOnOneCanonicalChord() {
        let map = assemble(keybinds: [KeybindParser.parse("split_vertical=cmd+shift+-")!])
        XCTAssertEqual(map[Chord(command: true, shift: true, key: "-")], .command(.splitVertical))
        XCTAssertEqual(map[Chord(command: true, shift: true, key: "_")], .command(.splitVertical))
        XCTAssertEqual(map.filter { $0.value == .command(.splitVertical) }.count, 1)
    }

    func test_lastKeybindWins() {
        let chord = Chord(command: true, key: "f")
        let map = assemble(keybinds: [
            .bind(chord, .command(.toggleBottomDrawer)), .bind(chord, .command(.toggleRightDrawer)),
        ])
        XCTAssertEqual(map[chord], .command(.toggleRightDrawer))
    }

    func test_toggleFloatKeybind_forUnknownID_isDropped() {
        let map = assemble(keybinds: [.bind(Chord(command: true, key: "y"), .toggleFloat("ghost"))])
        XCTAssertNil(map[Chord(command: true, key: "y")])
    }

    func test_scratchShipsOnCmdSemicolon() {
        XCTAssertEqual(assemble()[Chord(command: true, key: ";")], .toggleFloat("scratch"))
    }

    func test_scratchKeybind_isNotDroppedWithNoConfiguredFloats() {
        let map = assemble(
            floats: [], keybinds: [.bind(Chord(command: true, key: "y"), .toggleFloat("scratch"))])

        XCTAssertEqual(map[Chord(command: true, key: "y")], .toggleFloat("scratch"))
        XCTAssertNil(map[Chord(command: true, key: ";")], "a rebind moves it, leaving the default free")
    }

    func test_unbindingScratch_isHonored() {
        let assembled = KeymapAssembler.assemble(
            floats: [], keybinds: [.unbind(.toggleFloat("scratch"))])

        XCTAssertNil(assembled.map[Chord(command: true, key: ";")])
        XCTAssertEqual(assembled.unbound, [.toggleFloat("scratch")])
        XCTAssertEqual(assembled.diagnostics, [], "a config written on purpose says nothing")
    }

    func test_userFloatTakingScratchsChord_reportsItAgainstScratch() {
        let assembled = KeymapAssembler.assemble(
            floats: [float(id: "x", key: "cmd+;")], keybinds: [])

        XCTAssertEqual(assembled.map[Chord(command: true, key: ";")], .toggleFloat("x"))
        XCTAssertEqual(assembled.diagnostics.count, 1)
        XCTAssertEqual(assembled.diagnostics.first?.scope, .keybind(.toggleFloat("scratch")))
    }

    func test_scratchConflict_isAcceptableAndRevertable() {
        let taken = KeybindConflict(
            loser: .toggleFloat("scratch"), chord: Chord(command: true, key: ";"),
            winner: .command(.newTab))
        XCTAssertTrue(taken.isAcceptable)

        let holding = KeybindConflict(
            loser: .command(.newTab), chord: Chord(command: true, key: "t"),
            winner: .toggleFloat("scratch"))
        XCTAssertTrue(holding.isRevertable)
    }

    func test_unbindLine_leavesTheActionChordless_andSaysNothing() {
        let assembled = KeymapAssembler.assemble(
            floats: [float(id: "x", key: "cmd+j")], keybinds: [.unbind(.command(.scrollToSelection))])

        XCTAssertEqual(assembled.map[Chord(command: true, key: "j")], .toggleFloat("x"))
        XCTAssertFalse(assembled.map.values.contains(.command(.scrollToSelection)))
        XCTAssertEqual(assembled.diagnostics, [], "an unbind the user asked for is not a problem")
        XCTAssertEqual(assembled.unbound, [.command(.scrollToSelection)])
    }

    func test_theSameCollisionWithoutTheLine_stillRecordsTheFact() {
        let assembled = KeymapAssembler.assemble(floats: [float(id: "x", key: "cmd+j")], keybinds: [])

        XCTAssertEqual(assembled.diagnostics.map(\.scope), [.keybind(.command(.scrollToSelection))])
        XCTAssertEqual(assembled.unbound, [], "a displacement is not an intentional unbind")
    }

    func test_displacementLeavingNothing_isNotReportedAsUnbound() {
        let assembled = KeymapAssembler.assemble(floats: [float(id: "x", key: "cmd+t")], keybinds: [])

        XCTAssertFalse(assembled.map.values.contains(.command(.newTab)))
        XCTAssertEqual(assembled.unbound, [])
    }

    func test_unbindPlusABind_bindsAndIsNotUnbound() {
        let assembled = KeymapAssembler.assemble(
            floats: [],
            keybinds: [.unbind(.command(.searchNext)), .bind(Chord(command: true, key: "9"), .command(.searchNext))])

        XCTAssertEqual(assembled.map[Chord(command: true, key: "9")], .command(.searchNext))
        XCTAssertEqual(assembled.unbound, [])
    }

    func test_unbindingAFloat_isRefused() {
        let live = KeymapAssembler.assemble(
            floats: [float(id: "x", key: "cmd+shift+j")], keybinds: [.unbind(.toggleFloat("x"))])
        XCTAssertEqual(live.map[Chord(command: true, shift: true, key: "j")], .toggleFloat("x"))
        XCTAssertEqual(live.unbound, [])

        let ghost = KeymapAssembler.assemble(floats: [], keybinds: [.unbind(.toggleFloat("ghost"))])
        XCTAssertEqual(ghost.unbound, [], "a float action must never reach the set the writer emits")
    }

    func test_unbindOnItsOwn_dropsOnlyThatActionsDefaults() {
        let assembled = KeymapAssembler.assemble(floats: [], keybinds: [.unbind(.command(.increaseFontSize))])

        XCTAssertNil(assembled.map[Chord(command: true, key: "=")])
        XCTAssertNil(assembled.map[Chord(command: true, shift: true, key: "=")], "both defaults go")
        XCTAssertEqual(assembled.map[Chord(command: true, key: "-")], .command(.decreaseFontSize))
        XCTAssertEqual(assembled.diagnostics, [])
    }

    func test_floatStealingActionsOnlyChord_reportsDiagnostic() {
        let assembled = KeymapAssembler.assemble(floats: [float(id: "x", key: "cmd+t")], keybinds: [])
        XCTAssertEqual(assembled.map[Chord(command: true, key: "t")], .toggleFloat("x"))
        XCTAssertFalse(assembled.map.values.contains(.command(.newTab)))
        XCTAssertEqual(assembled.diagnostics.count, 1)
        XCTAssertEqual(assembled.diagnostics.first?.scope, .keybind(.command(.newTab)))
        XCTAssertTrue(
            assembled.diagnostics.first!.message.contains("toggle_float:x"), assembled.diagnostics.first!.message)
        XCTAssertTrue(assembled.diagnostics.first!.message.contains("⌘T"), assembled.diagnostics.first!.message)
    }

    func test_userKeybindStealingAnotherActionsChord_reportsDiagnostic() {
        let assembled = KeymapAssembler.assemble(
            floats: [], keybinds: [KeybindParser.parse("toggle_zoom=cmd+d")!])
        XCTAssertEqual(assembled.diagnostics.map(\.scope), [.keybind(.command(.splitVertical))])
    }

    func test_diagnostic_namesTheActionThatActuallyHoldsTheChord() {
        let assembled = KeymapAssembler.assemble(
            floats: [],
            keybinds: [
                KeybindParser.parse("toggle_zoom=cmd+d")!,
                KeybindParser.parse("new_window=cmd+d")!,
            ])
        XCTAssertEqual(assembled.map[Chord(command: true, key: "d")], .command(.newWindow))
        let message = assembled.diagnostics.first { $0.scope == .keybind(.command(.splitVertical)) }?.message
        XCTAssertEqual(message, "⌘D goes to new_window.")
    }

    func test_displacementLeavingAnotherChord_isNotADiagnostic() {
        XCTAssertNil(
            KeymapDefaults.map[Chord(command: true, shift: true, key: "u")],
            "a default claimed the fixture's landing chord; move the fixture to a free one")
        let assembled = KeymapAssembler.assemble(
            floats: [],
            keybinds: [
                KeybindParser.parse("split_vertical=cmd+shift+u")!,
                KeybindParser.parse("toggle_zoom=cmd+d")!,
            ])
        XCTAssertEqual(assembled.map[Chord(command: true, shift: true, key: "u")], .command(.splitVertical))
        XCTAssertEqual(assembled.diagnostics, [])
    }

    func test_cleanConfig_reportsNoDiagnostics() {
        XCTAssertEqual(KeymapAssembler.assemble(floats: [], keybinds: []).diagnostics, [])
    }

    private func usLayout(_ chord: Chord) -> Bool {
        let shiftedOnly: Set<String> = ["~", "!", "@", "#", "$", "%", "^", "&", "*", "(", ")", "_", "+", "|"]
        if !chord.shift, shiftedOnly.contains(chord.key) { return false }
        return true
    }

    func test_bindThatCantBeTyped_isIgnoredAndLeavesTheDefaultAlone() {
        let user = KeybindParser.parse("split_vertical=cmd+|")!
        let assembled = KeymapAssembler.assemble(floats: [], keybinds: [user], canType: usLayout)

        XCTAssertEqual(
            assembled.map[Chord(command: true, key: "d")], .command(.splitVertical),
            "an unusable line must not cost the action its default")
        XCTAssertNil(assembled.map[Chord(command: true, key: "|")], "and the dead chord isn't bound")
        XCTAssertEqual(assembled.diagnostics.count, 1)
        let diagnostic = assembled.diagnostics[0]
        XCTAssertEqual(diagnostic.scope, .keybind(.command(.splitVertical)))
        XCTAssertTrue(diagnostic.headline.contains("Unusable"), diagnostic.headline)
        XCTAssertTrue(diagnostic.message.contains("split_vertical=cmd+|"), diagnostic.message)
    }

    func test_sameBindOnALayoutThatCanTypeIt_isBoundWithNoComplaint() {
        let user = KeybindParser.parse("split_vertical=cmd+_")!
        let azerty: @MainActor (Chord) -> Bool = { _ in true }
        let assembled = KeymapAssembler.assemble(floats: [], keybinds: [user], canType: azerty)

        XCTAssertEqual(assembled.map[Chord(command: true, key: "_")], .command(.splitVertical))
        XCTAssertEqual(assembled.diagnostics, [])
    }

    func test_typeableBinds_areUnaffectedByTheCheck() {
        let assembled = KeymapAssembler.assemble(
            floats: [], keybinds: [KeybindParser.parse("new_tab=cmd+shift+opt+_")!], canType: usLayout)
        XCTAssertEqual(assembled.map[Chord(command: true, shift: true, option: true, key: "-")], .command(.newTab))
        XCTAssertEqual(assembled.diagnostics, [])
    }
}
