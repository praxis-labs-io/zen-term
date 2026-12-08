import AppKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class SearchLifecycleTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var originalConfig: GeneralConfig!
    private var controllers: [WindowController] = []
    private var root = FileManager.default.temporaryDirectory

    private static func spec(_ id: String) -> ToolFloat {
        ToolFloat(
            id: id, order: 0, title: id, icon: ToolFloatParser.defaultIcon, command: id, dir: nil,
            widthFraction: 0.85, heightFraction: 0.85, requiresGitRepo: false, persist: .window,
            toggle: Chord(command: true, shift: true, key: "b"))
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalOverride = TerminalSurfaceFactory.makeOverride
        originalConfig = GeneralConfig.current
        var config = GeneralConfig.builtIn
        config.floats = [Self.spec("btop")]
        GeneralConfig.setCurrentForTesting(config)
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-search-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        for controller in controllers {
            controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        }
        controllers = []
        TerminalSurfaceFactory.makeOverride = originalOverride
        GeneralConfig.setCurrentForTesting(originalConfig)
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private func makeWindow() -> WindowController {
        let controller = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), initialCWD: root)
        controller.mountAndStart()
        controllers.append(controller)
        return controller
    }

    private final class ModeHostSpy: KeyModeHosting {
        var modeHandler: ((NSEvent) -> Bool)?
        var isInstalled: Bool { modeHandler != nil }
    }

    private func keyDown(_ characters: String, flags: NSEvent.ModifierFlags = [], keyCode: UInt16 = 0)
        throws -> NSEvent
    {
        try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                context: nil, characters: characters, charactersIgnoringModifiers: characters,
                isARepeat: false, keyCode: keyCode))
    }

    private func focusedSurface(_ controller: WindowController) throws -> RecordingSurface {
        try XCTUnwrap(controller.focusedScrollTargetForTesting?.surface as? RecordingSurface)
    }

    func test_theChordOpensTheFieldAndInstallsTheKeyHandler() throws {
        let controller = makeWindow()
        let host = ModeHostSpy()
        controller.keyModeHost = host
        let panel = try XCTUnwrap(controller.focusedPanelForTesting)
        XCTAssertNil(panel.findFieldForTesting, "a resting pane shows no find field")

        controller.handle(.toggleSearch)

        XCTAssertTrue(controller.search.isActive)
        XCTAssertNotNil(panel.findFieldForTesting)
        XCTAssertTrue(host.isInstalled, "without the handler installed no bare `n` ever reaches the mode")
    }

    func test_theChordAgainRefocusesRatherThanOpeningASecondField() throws {
        let controller = makeWindow()
        let panel = try XCTUnwrap(controller.focusedPanelForTesting)

        controller.handle(.toggleSearch)
        let first = try XCTUnwrap(panel.findFieldForTesting)
        controller.search.enterScrollMode()
        XCTAssertFalse(controller.search.isEditing)

        controller.handle(.toggleSearch)

        XCTAssertTrue(controller.search.isEditing, "the chord puts the caret back in the field")
        XCTAssertIdentical(panel.findFieldForTesting, first, "a second field would stack on the first")
    }

    func test_theChordSeedsTheBarFromAMouseSelectionToo() throws {
        let controller = makeWindow()
        let surface = try focusedSurface(controller)
        surface.selectionText = "needle"

        controller.handle(.toggleSearch)

        XCTAssertEqual(surface.searches.last, "needle")
    }

    func test_whileTheFieldIsFocusedTheModeHandlerStandsDown() throws {
        let controller = makeWindow()
        let host = ModeHostSpy()
        controller.keyModeHost = host
        controller.handle(.toggleScrollMode)
        controller.handle(.toggleSearch)

        let handler = try XCTUnwrap(host.modeHandler)
        XCTAssertFalse(handler(try keyDown("j")), "a bare key must reach the field, not the mode")
        XCTAssertFalse(handler(try keyDown("n")), "including the keys phase two claims")
    }

    func test_inScrollModeTheModeHandlerTakesTheKeysBack() throws {
        let controller = makeWindow()
        let host = ModeHostSpy()
        controller.keyModeHost = host
        controller.handle(.toggleSearch)
        controller.search.enterScrollMode()

        let handler = try XCTUnwrap(host.modeHandler)
        XCTAssertTrue(handler(try keyDown("n")), "scroll mode's search owns n")
        XCTAssertFalse(
            handler(try keyDown("n", flags: .command)),
            "and still declines ⌘N, or the menu item dies while the field is up")
    }

    func test_withTheCaretBackInALivePaneTheHandlerLeavesEveryKeyToThePrompt() throws {
        let controller = makeWindow()
        let host = ModeHostSpy()
        controller.keyModeHost = host
        let surface = try focusedSurface(controller)
        controller.handle(.toggleSearch)
        controller.search.beginNeedleForTesting("error")
        XCTAssertTrue(controller.search.isEditing, "precondition: the caret is in the field")

        surface.focus()

        XCTAssertFalse(controller.search.isEditing, "the click into the pane took the caret")
        XCTAssertTrue(controller.search.isActive, "and find stays open")
        let handler = try XCTUnwrap(host.modeHandler)
        for key in ["n", "N", "\r", "\u{1b}"] {
            XCTAssertFalse(handler(try keyDown(key)), "\(key) belongs to the prompt, not the search")
        }
    }

    func test_leavingTheFieldStopsHoldingThePanesRenderUnfocused() throws {
        let controller = makeWindow()
        let surface = try focusedSurface(controller)
        controller.handle(.toggleSearch)
        XCTAssertEqual(surface.focusRenders.last, false, "precondition: editing holds the render unfocused")
        let before = surface.focusRenders.count

        surface.focus()

        let pushed = surface.focusRenders[before...]
        XCTAssertFalse(pushed.contains(false), "a prompt typed into must show its live cursor")
        XCTAssertTrue(pushed.contains(true))
    }

    func test_theStepChordsShareTheFieldsFirstStepAndFlush() throws {
        let controller = makeWindow()
        let surface = try focusedSurface(controller)
        controller.handle(.toggleSearch)
        controller.search.typeForTesting("ls")

        controller.handle(.findPrevious)

        XCTAssertEqual(surface.searches, ["ls"], "the debounced needle goes down before the chord steps it")
        XCTAssertEqual(surface.searchSteps, [.next], "and the first step lands on the newest, as the field's does")
    }

    func test_focusModeTakesTheFindFieldDownWithIt() throws {
        let controller = makeWindow()
        let host = ModeHostSpy()
        controller.keyModeHost = host
        let panel = try XCTUnwrap(controller.focusedPanelForTesting)
        controller.handle(.splitVertical)
        controller.window.contentView?.layoutSubtreeIfNeeded()
        controller.handle(.toggleSearch)
        controller.search.beginNeedleForTesting("error")
        XCTAssertTrue(controller.search.isEditing, "precondition: the caret is in the field")

        controller.handle(.toggleZoom)

        XCTAssertFalse(controller.search.isEditing, "a field left editing declines every key")
        XCTAssertFalse(controller.search.isActive)
        XCTAssertNil(panel.findFieldForTesting)
    }

    func test_everyWayOutOfScrollModeTakesTheFieldWithIt() throws {
        let exits: [(String, (WindowController, ModeHostSpy) throws -> Void)] = [
            ("q", { _, host in _ = try XCTUnwrap(host.modeHandler)(try self.keyDown("q")) }),
            ("i", { _, host in _ = try XCTUnwrap(host.modeHandler)(try self.keyDown("i")) }),
            ("the chord", { controller, _ in controller.handle(.toggleScrollMode) }),
        ]

        for (name, leave) in exits {
            let controller = makeWindow()
            let host = ModeHostSpy()
            controller.keyModeHost = host
            let surface = try focusedSurface(controller)
            let panel = try XCTUnwrap(controller.focusedPanelForTesting)
            controller.handle(.toggleSearch)
            controller.search.beginNeedleForTesting("error")
            controller.search.enterScrollMode()
            XCTAssertTrue(controller.scrollMode.isActive, "\(name): precondition")

            try leave(controller, host)

            XCTAssertFalse(controller.scrollMode.isActive, "\(name) must leave the mode")
            XCTAssertFalse(controller.search.isActive, "\(name) must end the search")
            XCTAssertNil(panel.findFieldForTesting, "\(name) must take the field down")
            XCTAssertEqual(surface.endSearchCount, 1, "\(name) must stop the engine, exactly once")
            XCTAssertFalse(
                host.isInstalled, "\(name) must give the prompt every key back, n and N included")
        }
    }

    func test_leavingAReaderOwnedScrollModeAlsoTakesTheFieldDown() throws {
        let controller = makeWindow()
        let host = ModeHostSpy()
        controller.keyModeHost = host
        let panel = try XCTUnwrap(controller.focusedPanelForTesting)
        controller.handle(.toggleScrollMode)
        controller.handle(.toggleSearch)
        controller.search.beginNeedleForTesting("error")
        controller.search.enterScrollMode()

        _ = try XCTUnwrap(host.modeHandler)(try keyDown("q"))

        XCTAssertFalse(controller.search.isActive)
        XCTAssertNil(panel.findFieldForTesting)
        XCTAssertFalse(host.isInstalled)
    }

    func test_findAndTheScrollModeItCommitsTo_leaveTheHeaderAlone() throws {
        let controller = makeWindow()
        let panel = try XCTUnwrap(controller.focusedPanelForTesting)

        let labelBefore = try XCTUnwrap(panel.shownHeaderForTesting?.nameForTesting)

        controller.handle(.toggleSearch)
        XCTAssertEqual(panel.shownHeaderForTesting?.nameForTesting, labelBefore, "the find field says what is live")

        controller.search.enterScrollMode()
        XCTAssertTrue(controller.scrollMode.isActive)
        XCTAssertEqual(panel.shownHeaderForTesting?.nameForTesting, labelBefore, "and so does the scroll cursor")
    }

    func test_handingOffOverAnOpenScrollModeStillReassertsTheUnfocusedRender() throws {
        let controller = makeWindow()
        let surface = try focusedSurface(controller)
        controller.handle(.toggleScrollMode)
        controller.handle(.toggleSearch)
        let before = surface.focusRenders.count

        controller.search.enterScrollMode()

        XCTAssertGreaterThan(
            surface.focusRenders.count, before, "no push at all means nothing reconciled the render")
        XCTAssertEqual(surface.focusRenders.last, false)
    }

    func test_escapeHandsTheKeyboardBackToThePane() throws {
        let controller = makeWindow()
        let surface = try focusedSurface(controller)
        controller.handle(.toggleSearch)
        let before = surface.focusCount

        controller.search.end()

        XCTAssertEqual(surface.focusCount, before + 1)
    }

    func test_theScrollChordDuringTypingHandsOffRatherThanStartingADeadMode() throws {
        let controller = makeWindow()
        let host = ModeHostSpy()
        controller.keyModeHost = host
        controller.handle(.toggleSearch)

        controller.handle(.toggleScrollMode)

        XCTAssertFalse(controller.search.isEditing, "the chord hands the keys to the pane")
        XCTAssertTrue(controller.scrollMode.isActive)
        let handler = try XCTUnwrap(host.modeHandler)
        XCTAssertTrue(handler(try keyDown("j")), "and the mode it left up actually takes keys")
    }

    func test_escapeGivesASelectionBackBeforeItClosesTheField() throws {
        let controller = makeWindow()
        let host = ModeHostSpy()
        controller.keyModeHost = host
        controller.handle(.toggleSearch)
        controller.search.enterScrollMode()
        let handler = try XCTUnwrap(host.modeHandler)
        _ = handler(try keyDown("v"))
        XCTAssertNotNil(controller.scrollMode.selection, "precondition")

        _ = handler(try keyDown("\u{1b}", keyCode: 53))

        XCTAssertNil(controller.scrollMode.selection, "the selection goes")
        XCTAssertTrue(controller.search.isActive, "the field stays")
    }

    func test_everyRetractionTakesTheFieldDownAndStopsTheEngine() throws {
        let retractions: [(String, (WindowController) -> Void)] = [
            (
                "a close confirm",
                {
                    $0.presentConfirm(
                        ConfirmPrompt(
                            title: "Close Pane", body: .message("Running work will stop."), confirmLabel: "Close"),
                        onConfirm: {})
                }
            ),
            ("the window closing", { $0.windowWillClose(Notification(name: NSWindow.willCloseNotification)) }),
            (
                "losing key window",
                {
                    $0.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
                }
            ),
            ("a tool float", { $0.handle(.toggleToolFloat("btop")) }),
            ("a modal card", { $0.handle(.toggleCommandPalette) }),
            ("moving pane focus", { $0.handle(.splitVertical) }),
            ("switching tabs", { $0.handle(.newTab) }),
        ]

        for (name, retract) in retractions {
            let controller = makeWindow()
            let host = ModeHostSpy()
            controller.keyModeHost = host
            let surface = try focusedSurface(controller)
            let panel = try XCTUnwrap(controller.focusedPanelForTesting)
            controller.handle(.toggleSearch)
            XCTAssertTrue(controller.search.isActive, "\(name): precondition")

            retract(controller)

            XCTAssertFalse(controller.search.isActive, "\(name) must end the search")
            XCTAssertNil(panel.findFieldForTesting, "\(name) must take the field down")
            XCTAssertEqual(surface.endSearchCount, 1, "\(name) must stop the engine")
            XCTAssertFalse(host.isInstalled, "\(name) must uninstall the app-global handler")
        }
    }

    func test_theChordOverAFocusedFieldLeavesTheEditingStateAlone() throws {
        let controller = makeWindow()
        controller.handle(.toggleSearch)
        XCTAssertTrue(controller.search.isEditing, "precondition")
        var changes = 0
        let previous = controller.search.onActiveChanged
        controller.search.onActiveChanged = { active in
            changes += 1
            previous?(active)
        }

        controller.handle(.toggleSearch)

        XCTAssertEqual(changes, 0, "refocusing a focused field flickers the pane's render through unfocused")
        XCTAssertTrue(controller.search.isEditing)
    }
}
