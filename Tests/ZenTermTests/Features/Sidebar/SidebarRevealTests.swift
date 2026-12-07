import AppKit
import PaneKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class SidebarRevealTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var controllers: [WindowController] = []
    private var originalConfig: GeneralConfig!

    private static let gutter: CGFloat = 20

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalConfig = GeneralConfig.current
        var config = GeneralConfig.builtIn
        config.windowGutter = Self.gutter
        GeneralConfig.setCurrentForTesting(config)
        Motion.isReduceMotionEnabled = { true }
        SidebarController.resetLastChoiceForTesting()
        originalOverride = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
    }

    override func tearDownWithError() throws {
        for controller in controllers {
            controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        }
        controllers = []
        TerminalSurfaceFactory.makeOverride = originalOverride
        SidebarController.resetLastChoiceForTesting()
        GeneralConfig.setCurrentForTesting(originalConfig)
        try super.tearDownWithError()
    }

    private func makeCollapsedController() throws -> WindowController {
        let controller = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), initialCWD: nil)
        controllers.append(controller)
        controller.mountAndStart()
        try click(controller.sidebarForTesting.liveToggleForTesting)
        XCTAssertFalse(controller.sidebarForTesting.isDocked)
        return controller
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func click(_ button: IconButton) throws {
        let event = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: button.window?.windowNumber ?? 0, context: nil, eventNumber: 0,
                clickCount: 1, pressure: 1))
        button.mouseDown(with: event)
    }

    private func click(_ row: NavRow) throws { try sendClick(to: row) }

    private func outlastTheExitGrace() { clock.advance(by: SidebarEdgeReveal.Timing().exitGrace) }

    func test_theWindowsToggle_takesAClickAtItsCenter_throughTheWorkspaceName() throws {
        let controller = try makeCollapsedController()
        XCTAssertTrue(try takesAClickAtItsCenter(controller.sidebarForTesting.windowToggleForTesting))
    }

    func test_pickingAWorkspaceFromTheCard_switchesToIt_andPutsTheCardAway() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        let other = controller.addWorkspaceForTesting(name: "api", folder: FileManager.default.temporaryDirectory)
        sidebar.reveal()

        try click(sidebar.view.rowsForTesting[1])

        XCTAssertEqual(controller.activeWorkspaceIDForTesting, other)
        XCTAssertFalse(sidebar.isRevealed, "the card has done its job, so it does not sit over the pane it opened")
    }

    func test_focusSidebar_overARevealedCard_takesTheKeyboard_andPinsIt() throws {
        let controller = try makeCollapsedController()
        controller.window.makeKeyAndOrderFront(nil)
        let sidebar = controller.sidebarForTesting
        sidebar.reveal()
        XCTAssertFalse(sidebar.hasFocus, "hover alone never touches the keyboard")

        controller.handle(.focusSidebar)

        XCTAssertTrue(sidebar.isRevealed, "the card it was already showing, not a second one")
        XCTAssertTrue(controller.window.firstResponder === sidebar.view.rowsForTesting.first)
        sidebar.edgeReveal.pointerIsInside = { false }
        sidebar.edgeReveal.recheck()
        outlastTheExitGrace()
        XCTAssertTrue(sidebar.isRevealed, "a card the keyboard opened is not the pointer's to dismiss")
    }

    func test_focusSidebar_overARevealedCard_endsAnActiveMode() throws {
        let controller = try makeCollapsedController()
        controller.window.makeKeyAndOrderFront(nil)
        let sidebar = controller.sidebarForTesting
        controller.handle(.toggleScrollMode)
        XCTAssertTrue(controller.scrollMode.isActive, "premise: the pane is in a mode")
        sidebar.reveal()

        controller.handle(.focusSidebar)

        XCTAssertFalse(
            controller.scrollMode.isActive, "the card has the keyboard, so the pane's mode points at nothing")
    }

    func test_clearingAConfirm_lettingTheQueuedExitFinish() throws {
        let controller = try makeCollapsedController()
        controller.window.makeKeyAndOrderFront(nil)
        let sidebar = controller.sidebarForTesting
        sidebar.edgeReveal.pointerIsInside = { false }
        sidebar.reveal()
        controller.handle(.closeTab)
        XCTAssertTrue(controller.isConfirmOpen, "premise: the confirm pins the card")
        sidebar.edgeReveal.recheck()
        outlastTheExitGrace()
        XCTAssertTrue(sidebar.isRevealed, "the pin holds it while the pointer is away")

        let content = try XCTUnwrap(controller.window.contentView)
        let cancel = try XCTUnwrap(
            descendants(of: content).compactMap { $0 as? AppButton }.first { $0.title == "Cancel" })
        cancel.performClick(nil)
        outlastTheExitGrace()

        XCTAssertFalse(sidebar.isRevealed, "and clearing the pin lets the exit it swallowed finish")
    }

    private func enterStrip(_ reveal: SidebarEdgeReveal) throws {
        reveal.stripForTesting.mouseEntered(with: try enterExitEvent(.mouseEntered, on: reveal))
    }

    private func leaveStrip(_ reveal: SidebarEdgeReveal, at point: NSPoint) throws {
        let strip = reveal.stripForTesting
        let inWindow = strip.convert(point, to: nil)
        let event = try XCTUnwrap(
            NSEvent.enterExitEvent(
                with: .mouseExited, location: inWindow, modifierFlags: [], timestamp: 0,
                windowNumber: strip.window?.windowNumber ?? 0, context: nil, eventNumber: 0,
                trackingNumber: 0, userData: nil))
        strip.mouseExited(with: event)
    }

    private func leaveStripRight(_ reveal: SidebarEdgeReveal) throws {
        let strip = reveal.stripForTesting
        try leaveStrip(reveal, at: NSPoint(x: strip.bounds.maxX + 4, y: strip.bounds.midY))
    }

    private func enterExitEvent(_ type: NSEvent.EventType, on reveal: SidebarEdgeReveal) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.enterExitEvent(
                with: type, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: reveal.stripForTesting.window?.windowNumber ?? 0, context: nil,
                eventNumber: 0, trackingNumber: 0, userData: nil))
    }

    private func outlastTheHold() { clock.advance(by: SidebarEdgeReveal.Timing().holdDelay) }

    func test_restingAtTheEdge_revealsAfterTheHold() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        sidebar.edgeReveal.pointerIsInside = { true }

        try enterStrip(sidebar.edgeReveal)
        XCTAssertFalse(sidebar.isRevealed, "a pointer passing the edge must not flash the card")

        outlastTheHold()

        XCTAssertTrue(sidebar.isRevealed)
    }

    func test_focusInsideTheCard_pinsItAgainstAnExit() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        sidebar.edgeReveal.pointerIsInside = { false }
        sidebar.reveal()
        let row = try XCTUnwrap(sidebar.view.rowsForTesting.first)
        row.takeKeyboardFocus()

        try leaveStripRight(sidebar.edgeReveal)
        outlastTheExitGrace()

        XCTAssertTrue(sidebar.isRevealed, "the card keeps the keyboard it was given")
    }

    func test_aModalOnScreen_stopsTheEdgeArming() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        sidebar.edgeReveal.pointerIsInside = { true }

        controller.handle(.openSettings)
        XCTAssertTrue(controller.isModalOverlayOpen)

        try enterStrip(sidebar.edgeReveal)
        outlastTheHold()

        XCTAssertFalse(
            sidebar.isRevealed,
            "tracking is geometric, so a modal covering the strip does not stop it on its own")
    }

    func test_aToolFloatOnScreen_stopsTheEdgeArming() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        sidebar.edgeReveal.pointerIsInside = { true }
        XCTAssertFalse(sidebar.edgeReveal.isSuppressed(), "nothing is covering the panes yet")

        controller.handle(.toggleToolFloat(ToolFloat.scratch.id))
        waitUntil(controller.floatsForTesting.isOpen, "the scratch float to open")

        XCTAssertTrue(sidebar.edgeReveal.isSuppressed(), "a float over the panes owns the pointer")
    }

    func test_peekSidebarChord_floatsTheCard_leavesThePaneTheKeyboard_andAgainPutsItAway() throws {
        let controller = try makePeekableController()
        controller.window.makeKeyAndOrderFront(nil)
        let sidebar = controller.sidebarForTesting
        let responderBefore = controller.window.firstResponder
        sidebar.edgeReveal.pointerIsInside = { false }

        try pressPeekSidebar(in: controller)

        XCTAssertTrue(sidebar.isRevealed, "the chord floats the card the edge would")
        XCTAssertTrue(sidebar.column.isFloating)
        XCTAssertFalse(sidebar.hasFocus, "a peek is a look, so the pane keeps typing")
        XCTAssertTrue(controller.window.firstResponder === responderBefore)
        sidebar.edgeReveal.recheck()
        outlastTheExitGrace()
        XCTAssertTrue(sidebar.isRevealed, "the pointer never opened it, so its absence does not put it away")

        try pressPeekSidebar(in: controller)

        XCTAssertFalse(sidebar.isRevealed, "a second press puts it away")
    }

    func test_peekSidebarChord_goesToThePane_whileTheSidebarIsDocked() throws {
        let controller = try makeCollapsedController()
        controller.window.makeKeyAndOrderFront(nil)
        controller.handle(.toggleSidebar)
        XCTAssertTrue(controller.sidebarForTesting.isDocked, "premise: the sidebar docked again")
        let keys = KeyInterceptor()
        keys.setKeymap(KeymapDefaults.map)
        keys.passThroughGuard = { chord, action in
            controller.passesThrough(chord, as: action, firstResponder: controller.window.firstResponder)
        }

        let route = keys.resolve(Chord(command: true, key: "s"))

        XCTAssertEqual(route, .deferToTerminal, "a docked sidebar has nothing to peek, so the pane keeps ⌘S")
        XCTAssertFalse(controller.sidebarForTesting.isRevealed)
    }

    func test_peekSidebarChord_goesToTheProgramInFront_onceAFloatOrModalSuppressesThePeek() throws {
        let controller = try makeCollapsedController()
        var suppressed = false
        controller.sidebarForTesting.edgeReveal.isSuppressed = { suppressed }
        try pressPeekSidebar(in: controller)
        XCTAssertTrue(controller.sidebarForTesting.isRevealed, "premise: the chord floated the card")
        suppressed = true
        let keys = KeyInterceptor()
        keys.setKeymap(KeymapDefaults.map)
        keys.passThroughGuard = { chord, action in
            controller.passesThrough(chord, as: action, firstResponder: controller.window.firstResponder)
        }

        let route = keys.resolve(Chord(command: true, key: "s"))

        XCTAssertEqual(route, .deferToTerminal, "a float over a peeked card lost ⌘S to the peek")
    }

    // The real suppression reads the key window and the mouse buttons, which the desktop flips mid-suite.
    private func makePeekableController() throws -> WindowController {
        let controller = try makeCollapsedController()
        controller.sidebarForTesting.edgeReveal.isSuppressed = { false }
        return controller
    }

    private func pressPeekSidebar(in controller: WindowController) throws {
        let keys = KeyInterceptor()
        keys.setKeymap(KeymapDefaults.map)
        keys.onReservedChord = { controller.handle($0) }
        let event = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: 0,
                windowNumber: controller.window.windowNumber, context: nil, characters: "s",
                charactersIgnoringModifiers: "s", isARepeat: false, keyCode: 1))
        XCTAssertNil(keys.route(event), "the shortcut is claimed, not passed to the pane")
    }
}
