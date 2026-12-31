import AppKit
import WorktreeKit
import XCTest
import ZenTermCore

@testable import ZenTerm

final class ConfigWarningToastTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-diagnostic-toast-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        ConfigLoader.defaultRootOverrideForTesting = tempRoot
        AppConfig.reload()
    }

    override func tearDownWithError() throws {
        ConfigReset.toBuiltIn()
        try? FileManager.default.removeItem(at: tempRoot)
        try super.tearDownWithError()
    }

    private func diagnostic(
        _ action: KeyAction, lost chord: KeyChord, to winner: KeyAction
    ) -> ConfigWarning {
        ConfigWarning(scope: .keybind(action), problem: .chordTaken(chord, by: winner))
    }

    private var splitVerticalLostBackslash: ConfigWarning {
        diagnostic(
            .command(.splitVertical), lost: KeyChord(command: true, shift: true, key: "\\"),
            to: .command(.toggleFocusMode)
        )
    }

    private var paletteOnAMenuChord: ConfigWarning {
        ConfigWarning(
            scope: .keybind(.command(.toggleCommandPalette)),
            problem: .menuBind(KeyChord(command: true, key: "q"), menuItem: "Quit"))
    }

    private var newTabUnusableBind: ConfigWarning {
        ConfigWarning(scope: .keybind(.command(.newTab)), problem: .unusableBind(KeyChord(command: true, key: "|")))
    }

    private var newTabLostCmdT: ConfigWarning {
        diagnostic(.command(.newTab), lost: KeyChord(command: true, key: "t"), to: .toggleFloat("btop"))
    }

    func test_noDiagnostics_producesNoToast() {
        XCTAssertNil(ConfigWarning.toast(for: []), "a clean config must stay silent")
    }

    func test_announce_newConflict_speaksUp() {
        let one = [paletteOnAMenuChord]
        XCTAssertNotNil(ConfigWarning.announcement(for: one, alreadyAnnounced: []))
    }

    func test_announce_sameConflictTwice_staysQuiet() {
        let one = [paletteOnAMenuChord]
        XCTAssertNil(ConfigWarning.announcement(for: one, alreadyAnnounced: one))
    }

    func test_announce_aChangedConflictSet_speaksUpAgain() {
        let before = [paletteOnAMenuChord]
        let after = before + [newTabUnusableBind]
        XCTAssertNotNil(ConfigWarning.announcement(for: after, alreadyAnnounced: before))
    }

    func test_announce_conflictResolved_staysQuiet() {
        let before = [paletteOnAMenuChord]
        XCTAssertNil(ConfigWarning.announcement(for: [], alreadyAnnounced: before))
    }

    func test_announce_cleanConfigStaysQuietOnEveryReload() {
        XCTAssertNil(ConfigWarning.announcement(for: [], alreadyAnnounced: []))
    }

    func test_oneProblem_keepsTheFullSentence() throws {
        let content = try XCTUnwrap(ConfigWarning.toast(for: [newTabUnusableBind]))
        XCTAssertEqual(content.variant, .warning, "a working-but-surprising config is a warning, not a failure")
        XCTAssertEqual(content.title, "New Tab Has an Unusable Shortcut")
        XCTAssertEqual(content.message, "new_tab=cmd+| can't be typed on your keyboard. Ignoring it.")
    }

    func test_chordTaken_readsAsAStandingState() {
        XCTAssertEqual(splitVerticalLostBackslash.message, "⌘⇧\\ goes to toggle_focus_mode.")
        XCTAssertTrue(splitVerticalLostBackslash.isChordConflict, "it gets its own card")
        XCTAssertFalse(newTabUnusableBind.isChordConflict)
        XCTAssertFalse(paletteOnAMenuChord.isChordConflict)
    }

    func test_severalProblems_areOneCompactLineEach() throws {
        let content = try XCTUnwrap(ConfigWarning.toast(for: [paletteOnAMenuChord, newTabUnusableBind]))
        XCTAssertEqual(content.title, "2 Problems in Your Config")
        XCTAssertEqual(
            content.messageLabels, ["Command Palette:", "New Tab:"], "each setting's name heads its problem")
        XCTAssertEqual(
            content.message,
            """
            Command Palette:
            cmd+q → Quit

            New Tab:
            cmd+| can't be typed
            """)
        XCTAssertFalse(
            try XCTUnwrap(content.message).contains("in your config"),
            "the title already says it; repeating it per line is what forced the wrap")
    }

    func test_summaryLines_fitTheToastWithoutWrapping() throws {
        let realistic: [ConfigWarning] = [
            splitVerticalLostBackslash,
            newTabLostCmdT,
            diagnostic(
                .command(.toggleBottomDrawer), lost: KeyChord(command: true, key: "b"), to: .command(.toggleRightDrawer)
            ),
            ConfigWarning(
                scope: .keybind(.command(.toggleCommandPalette)),
                problem: .unusableBind(KeyChord(command: true, key: "|"))),
        ]
        for diagnostic in realistic {
            for line in diagnostic.summary.split(separator: "\n") {
                let width = (String(line) as NSString)
                    .size(withAttributes: [.font: ToastView.messageFont]).width
                XCTAssertLessThanOrEqual(
                    width, ToastView.messageMaxWidth,
                    "wraps at \(Int(width))pt > \(Int(ToastView.messageMaxWidth))pt: \(line)")
            }
        }
    }

    func test_unusableBind_readsDifferentlyFromAStolenChord() {
        let unusable = ConfigWarning(
            scope: .keybind(.command(.splitVertical)), problem: .unusableBind(KeyChord(command: true, key: "|")))
        XCTAssertEqual(unusable.headline, "Split Vertically Has an Unusable Shortcut")
        XCTAssertEqual(unusable.detail, "cmd+| can't be typed")
        XCTAssertTrue(unusable.message.contains("split_vertical=cmd+|"), unusable.message)
    }

    func test_nonKeybindProblems_surfaceInTheToast() throws {
        let content = try XCTUnwrap(
            ConfigWarning.toast(
                for: [
                    ConfigDiagnostic(key: "font-size", problem: .clamped(value: 200, to: 32)),
                    ConfigDiagnostic(
                        key: "float", problem: .floatDropped(.missingCommand(id: "open-lazygit", title: "Open Lazygit"))
                    ),
                ].map { ConfigWarning($0) }))
        XCTAssertEqual(content.title, "2 Problems in Your Config")
        let message = try XCTUnwrap(content.message)
        XCTAssertTrue(message.contains("font-size"), message)
        XCTAssertTrue(message.contains("Open Lazygit"), message)
    }

    func test_nonKeybindSummaryLines_fitTheToastWithoutWrapping() {
        let (id, title) = ("open-lazygit-in-worktree", "Open Lazygit in Worktree")
        let realistic = [
            ConfigDiagnostic(key: "bottom-drawer-fraction", problem: .clamped(value: 0.05, to: 0.1)),
            ConfigDiagnostic(
                key: "cursor-style", problem: .invalidValue(got: "rectangle", expected: "block, bar, or underline")),
            ConfigDiagnostic(key: "float", problem: .floatDropped(.missingCommand(id: id, title: title))),
            ConfigDiagnostic(
                key: "float",
                problem: .floatField(
                    id: id, title: title, problem: .fractionClamped(field: .height, got: "0.05", to: 0.2))),
        ].map { ConfigWarning($0) }
        for diagnostic in realistic {
            for line in diagnostic.summary.split(separator: "\n") {
                let width = (String(line) as NSString)
                    .size(withAttributes: [.font: ToastView.messageFont]).width
                XCTAssertLessThanOrEqual(
                    width, ToastView.messageMaxWidth,
                    "wraps at \(Int(width))pt > \(Int(ToastView.messageMaxWidth))pt: \(line)")
            }
        }
    }

    func test_announce_sameConflictsInADifferentOrder_staysQuiet() {
        let a = splitVerticalLostBackslash
        let b = newTabLostCmdT
        XCTAssertNil(ConfigWarning.announcement(for: [a, b], alreadyAnnounced: [b, a]))
    }

    func test_aFloatLosingItsChord_isSurfacedByTheToast() throws {
        try "float = title:btop command:btop key:cmd+y title:BTop\nkeybind = new_tab=cmd+y\n"
            .write(to: tempRoot.appendingPathComponent("config"), atomically: true, encoding: .utf8)
        AppConfig.reload()

        XCTAssertEqual(LoadedConfig.current.diagnostics.map(\.scope), [.keybind(.toggleFloat("btop"))])
        let content = try XCTUnwrap(ConfigWarning.toast(for: LoadedConfig.current.diagnostics))
        XCTAssertTrue(content.title.contains("BTop"), content.title)
        XCTAssertFalse(content.title.contains("btop Has"), "fell back to the raw id: \(content.title)")
        let message = try XCTUnwrap(content.message)
        XCTAssertTrue(message.contains("new_tab"), message)
    }

    func test_aConfigThatStealsAChord_producesAToast() throws {
        try "keybind = toggle_focus_mode=cmd+d\n"
            .write(to: tempRoot.appendingPathComponent("config"), atomically: true, encoding: .utf8)
        AppConfig.reload()

        let content = try XCTUnwrap(ConfigWarning.toast(for: LoadedConfig.current.diagnostics))
        XCTAssertTrue(content.title.contains("Split Vertically"), content.title)
        let message = try XCTUnwrap(content.message)
        XCTAssertTrue(message.contains("toggle_focus_mode"), message)
    }
}
