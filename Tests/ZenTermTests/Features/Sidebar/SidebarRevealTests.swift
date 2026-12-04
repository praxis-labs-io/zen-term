import AppKit
import PaneKit
import TerminalKit
import XCTest

@testable import ZenTerm

@MainActor
final class SidebarRevealTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var controllers: [WindowController] = []
    private var originalConfig: GeneralConfig!

    private static let gutter: CGFloat = 20
    private var originalHold: TimeInterval = 0
    private var originalGrace: TimeInterval = 0

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalConfig = GeneralConfig.current
        var config = GeneralConfig.builtIn
        config.windowGutter = Self.gutter
        GeneralConfig.setCurrentForTesting(config)
        Motion.isReduceMotionEnabled = { true }
        SidebarController.resetLastChoiceForTesting()
        GitRepoStatus.resetForTesting()
        originalOverride = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
        originalHold = SidebarEdgeReveal.holdDelay
        originalGrace = SidebarEdgeReveal.exitGrace
        SidebarEdgeReveal.holdDelay = 0.02
        SidebarEdgeReveal.exitGrace = 0.02
    }

    override func tearDownWithError() throws {
        for controller in controllers {
            controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        }
        controllers = []
        TerminalSurfaceFactory.makeOverride = originalOverride
        SidebarController.resetLastChoiceForTesting()
        GitRepoStatus.resetForTesting()
        GeneralConfig.setCurrentForTesting(originalConfig)
        SidebarEdgeReveal.holdDelay = originalHold
        SidebarEdgeReveal.exitGrace = originalGrace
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

    private func frame(of view: NSView, in controller: WindowController) -> NSRect {
        controller.containerForTesting.layoutSubtreeIfNeeded()
        return view.convert(view.bounds, to: controller.containerForTesting)
    }

    private func pane(in controller: WindowController) throws -> PanelHostView {
        try XCTUnwrap(controller.focusedPanelForTesting)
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

    private static let landingTimeout: TimeInterval = 10

    private func awaitTheColumnLanding(_ sidebar: SidebarController) {
        waitUntil(sidebar.windowToggleForTesting.isHidden, "the column to land", timeout: Self.landingTimeout)
    }

    private func awaitTheColumnUndressed(_ sidebar: SidebarController) {
        waitUntil(!sidebar.column.isFloating, "the column to shed the card", timeout: Self.landingTimeout)
    }

    private func awaitTheWindowButtonsLanding(_ controller: WindowController) {
        let close = controller.window.standardWindowButton(.closeButton)
        waitUntil(
            close?.layer?.animation(forKey: HostWindow.slideKey) == nil, "the window buttons to land",
            timeout: Self.landingTimeout)
    }

    private func outlastTheFade() {
        let done = expectation(description: "the fade finishes")
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.pageSlideDuration + 0.15) { done.fulfill() }
        wait(for: [done], timeout: 2)
    }

    func test_reveal_floatsTheCardAtTheGutter_withoutMovingThePanes() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        let paneBefore = frame(of: try pane(in: controller), in: controller)

        sidebar.reveal()

        XCTAssertTrue(sidebar.isRevealed)
        let card = frame(of: sidebar.column, in: controller)
        let container = controller.containerForTesting.bounds
        XCTAssertEqual(card.minX, Self.gutter)
        XCTAssertEqual(card.width, SidebarView.width)
        XCTAssertEqual(card.minY, Self.gutter, "the card clears the bottom gutter")
        XCTAssertEqual(card.maxY, container.height - ChromeMetrics.windowGutter, "the card clears the top gutter")
        XCTAssertEqual(
            frame(of: try pane(in: controller), in: controller), paneBefore,
            "the card floats over the panes, so nothing reflows and no surface resizes")
    }

    func test_reveal_dressesTheColumnAsACard() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting

        sidebar.reveal()

        XCTAssertTrue(sidebar.column.isFloating)
        XCTAssertEqual(sidebar.column.layer?.cornerRadius, PanelHostView.cornerRadius, "the panes' corner")
        XCTAssertNotNil(sidebar.column.shadow)
        XCTAssertFalse(sidebar.view.isHidden)
    }

    func test_reveal_coversTheWorkspaceName_ratherThanHidingIt() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        let container = controller.containerForTesting
        XCTAssertFalse(sidebar.lead.isHidden, "collapsed, the workspace name leads the tab bar")

        sidebar.reveal()

        XCTAssertFalse(
            sidebar.lead.isHidden,
            "hiding it makes the name blink on every reveal, so the card paints over it instead")
        let lead = try XCTUnwrap(container.subviews.firstIndex(of: sidebar.lead))
        let card = try XCTUnwrap(container.subviews.firstIndex(of: sidebar.column))
        XCTAssertGreaterThan(card, lead, "and painting over it only works if the card is in front")
    }

    func test_reveal_neverChangesTheDockedChoice() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting

        sidebar.reveal()
        XCTAssertFalse(sidebar.isDocked)
        XCTAssertTrue(sidebar.isRevealed, "premise: there is a card to put away")

        sidebar.hideReveal()
        awaitTheColumnUndressed(sidebar)

        XCTAssertFalse(sidebar.isDocked)
        XCTAssertFalse(sidebar.isRevealed)
    }

    func test_hideReveal_returnsTheColumnFlushAndUndressed() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        sidebar.reveal()
        XCTAssertTrue(sidebar.column.isFloating, "premise: the card is dressed")

        sidebar.hideReveal()
        awaitTheColumnUndressed(sidebar)

        XCTAssertFalse(sidebar.column.isFloating)
        XCTAssertEqual(frame(of: sidebar.column, in: controller).minX, 0)
        XCTAssertTrue(sidebar.view.isHidden)
        XCTAssertFalse(sidebar.lead.isHidden, "the workspace name comes back")
        XCTAssertEqual(sidebar.column.layer?.opacity, 1, "or the toggle's column stays faded out")
    }

    private struct Insets: Equatable {
        let leading: CGFloat
        let trailing: CGFloat
        let top: CGFloat
        let bottom: CGFloat
    }

    private func insets(of sidebar: SidebarController, in controller: WindowController) throws -> Insets {
        let column = frame(of: sidebar.column, in: controller)
        let firstRow = frame(of: try XCTUnwrap(sidebar.view.rowsForTesting.first), in: controller)
        let toggle = frame(of: sidebar.cardToggleForTesting, in: controller)
        return Insets(
            leading: firstRow.minX - column.minX, trailing: column.maxX - firstRow.maxX,
            top: column.maxY - firstRow.maxY, bottom: toggle.minY - column.minY)
    }

    func test_theCard_keepsTheDockedInsetsOnAllFourSides() throws {
        let controller = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), initialCWD: nil)
        controllers.append(controller)
        controller.mountAndStart()
        let sidebar = controller.sidebarForTesting
        let docked = try insets(of: sidebar, in: controller)

        try click(sidebar.liveToggleForTesting)
        sidebar.reveal()

        let floating = try insets(of: sidebar, in: controller)
        XCTAssertEqual(floating.leading, docked.leading)
        XCTAssertEqual(floating.trailing, docked.trailing)
        XCTAssertEqual(floating.bottom, docked.bottom)
        XCTAssertEqual(
            floating.top, docked.top + Self.gutter,
            "the card's top edge ate the window gutter the heading used to sit under, so it owes it back")
    }

    func test_theCardsToggle_sitsExactlyOnTheWindowsOnce_docked() throws {
        let controller = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), initialCWD: nil)
        controllers.append(controller)
        controller.mountAndStart()
        let sidebar = controller.sidebarForTesting

        XCTAssertEqual(
            frame(of: sidebar.cardToggleForTesting, in: controller),
            frame(of: sidebar.windowToggleForTesting, in: controller),
            "docked, the two swap places without either one being seen to move")
        XCTAssertTrue(sidebar.windowToggleForTesting.isHidden, "and only one of them is on screen")
    }

    func test_theWindowsToggle_takesAClickAtItsCenter_throughTheWorkspaceName() throws {
        let controller = try makeCollapsedController()
        XCTAssertTrue(try takesAClickAtItsCenter(controller.sidebarForTesting.windowToggleForTesting))
    }

    func test_theWindowsToggle_holdsTheCorner_andNeverMoves() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        let home = frame(of: sidebar.windowToggleForTesting, in: controller)

        sidebar.reveal()

        XCTAssertFalse(
            sidebar.windowToggleForTesting.isHidden, "it holds the corner while the card is still arriving")
        XCTAssertEqual(frame(of: sidebar.windowToggleForTesting, in: controller), home)
        awaitTheColumnLanding(sidebar)
        XCTAssertTrue(sidebar.windowToggleForTesting.isHidden, "the card's own toggle has landed over it")

        sidebar.hideReveal()

        XCTAssertFalse(sidebar.windowToggleForTesting.isHidden, "back before the card uncovers it")
        XCTAssertEqual(frame(of: sidebar.windowToggleForTesting, in: controller), home)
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
        outlastTheFade()
        XCTAssertTrue(sidebar.isRevealed, "a card the keyboard opened is not the pointer's to dismiss")
    }

    func test_dockingARevealedCard_landsDockedWithNoCardChrome() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        sidebar.reveal()

        try click(sidebar.liveToggleForTesting)

        XCTAssertTrue(sidebar.isDocked)
        XCTAssertFalse(sidebar.isRevealed)
        XCTAssertFalse(sidebar.column.isFloating)
        XCTAssertEqual(frame(of: sidebar.column, in: controller).minX, 0)
        XCTAssertEqual(
            frame(of: try pane(in: controller), in: controller).minX > Self.gutter, true,
            "docking pushes the canvas, which revealing never does")
    }

    func test_dockingARevealedCard_fadesItsFillOut() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        Motion.isReduceMotionEnabled = { false }
        sidebar.reveal()
        let layer = try XCTUnwrap(sidebar.column.layer)
        let revealedFill = try XCTUnwrap(layer.backgroundColor)

        try click(sidebar.liveToggleForTesting)

        let fade = try XCTUnwrap(
            layer.animation(forKey: "motion.backgroundColor") as? CABasicAnimation,
            "without it the card's fill drops to the window's tint in one frame")
        XCTAssertTrue(
            CFEqual(try XCTUnwrap(fade.fromValue) as CFTypeRef, revealedFill),
            "the fade starts from the fill the card is wearing")
        XCTAssertTrue(
            CFEqual(try XCTUnwrap(fade.toValue) as CFTypeRef, try XCTUnwrap(revealedFill.copy(alpha: 0))),
            "and ends on the same fill at zero alpha, so it never crosses another color")
        XCTAssertEqual(fade.duration, Motion.pageSlideDuration, "and it lands with the slide")

        awaitTheColumnUndressed(sidebar)

        XCTAssertNil(layer.backgroundColor, "docked, the column carries no fill of its own")
    }

    func test_dockingARevealedCard_handsThePaneItsFocusBorderBack() throws {
        let controller = try makeCollapsedController()
        controller.handle(.splitVertical)
        let sidebar = controller.sidebarForTesting
        let panel = try pane(in: controller)
        sidebar.reveal()
        XCTAssertEqual(panel.borderForTesting.width, ChromeMetrics.Border.width)

        try click(sidebar.liveToggleForTesting)

        XCTAssertTrue(sidebar.isDocked)
        XCTAssertEqual(
            panel.borderForTesting.width, ChromeMetrics.Border.paneFocus,
            "hover never took the keyboard, so nothing else hands the focus border back")
    }

    func test_aLiveGutterChange_movesAllFourOfTheCardsEdges() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        sidebar.reveal()

        var config = GeneralConfig.builtIn
        config.windowGutter = Self.gutter * 2
        GeneralConfig.setCurrentForTesting(config)
        sidebar.reapplyChromeLayout()

        let card = frame(of: sidebar.column, in: controller)
        let container = controller.containerForTesting.bounds
        XCTAssertEqual(card.minX, Self.gutter * 2, "leading")
        XCTAssertEqual(card.minY, Self.gutter * 2, "bottom")
        XCTAssertEqual(container.maxY - card.maxY, ChromeMetrics.windowGutter, "top")
    }

    func test_aHoldThatFiresMidCollapse_isRefused_soTheSlideKeepsTheColumn() throws {
        Motion.isReduceMotionEnabled = { false }
        let controller = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), initialCWD: nil)
        controllers.append(controller)
        controller.mountAndStart()
        let sidebar = controller.sidebarForTesting

        try click(sidebar.liveToggleForTesting)
        sidebar.reveal()

        XCTAssertFalse(sidebar.isRevealed, "the slide owns the column until it lands")
        waitUntil(sidebar.view.isHidden, "the collapse to land", timeout: Self.landingTimeout)
        XCTAssertFalse(sidebar.column.isFloating, "so the slide's completion never strips a card's chrome")
    }

    func test_clickingAboveTheCard_putsItAway() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        sidebar.edgeReveal.pointerIsInside = { false }
        sidebar.reveal()
        let card = frame(of: sidebar.column, in: controller)
        let strip = sidebar.edgeReveal.stripForTesting
        XCTAssertGreaterThan(
            frame(of: strip, in: controller).maxY, card.maxY, "the grown strip stands taller than the card")

        let above = controller.containerForTesting.convert(
            NSPoint(x: card.midX, y: card.maxY + 4), to: nil)
        let click = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: above, modifierFlags: [], timestamp: 0,
                windowNumber: controller.window.windowNumber, context: nil, eventNumber: 0,
                clickCount: 1, pressure: 1))

        _ = sidebar.edgeReveal.clickForTesting(click)

        XCTAssertFalse(sidebar.isRevealed, "the title bar is not the card, however far the hot zone reaches")
    }

    func test_theCardStopsTakingClicks_theMomentItStartsLeaving() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        sidebar.reveal()
        controller.containerForTesting.layoutSubtreeIfNeeded()
        let onTheCard = frame(of: sidebar.column, in: controller)
        let point = controller.containerForTesting.convert(
            NSPoint(x: onTheCard.midX, y: onTheCard.midY), to: sidebar.column.superview)
        XCTAssertNotNil(sidebar.column.hitTest(point), "the card takes its own clicks while it is up")

        sidebar.hideReveal()

        XCTAssertNil(
            sidebar.column.hitTest(point), "a card fading out must not swallow the click meant for the pane")
    }

    func test_activatingTheWindowWithThePointerAtTheEdge_armsTheReveal() throws {
        let controller = try makeCollapsedController()
        controller.window.makeKeyAndOrderFront(nil)
        let sidebar = controller.sidebarForTesting
        sidebar.edgeReveal.pointerIsInside = { true }

        sidebar.edgeReveal.recheck()

        waitUntil(sidebar.isRevealed, "an activated window sends no enter for a pointer that never left")
    }

    func test_aLiveGutterChange_movesTheHotZoneWithTheCard() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        sidebar.reveal()

        var config = GeneralConfig.builtIn
        config.windowGutter = Self.gutter * 2
        GeneralConfig.setCurrentForTesting(config)
        sidebar.reapplyChromeLayout()

        XCTAssertEqual(
            frame(of: sidebar.edgeReveal.stripForTesting, in: controller).width,
            Self.gutter * 2 + SidebarView.width,
            "the live region is the card grown to the window, so it moves when the gutter does")
    }

    func test_aClickOnTheCardsOwnMenu_neverDismissesIt() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        sidebar.edgeReveal.pointerIsInside = { false }
        sidebar.reveal()
        sidebar.setHoverCovered(true)
        let card = frame(of: sidebar.column, in: controller)

        let beyond = controller.containerForTesting.convert(
            NSPoint(x: card.maxX + 60, y: card.midY), to: nil)
        let click = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: beyond, modifierFlags: [], timestamp: 0,
                windowNumber: controller.window.windowNumber, context: nil, eventNumber: 0,
                clickCount: 1, pressure: 1))

        _ = sidebar.edgeReveal.clickForTesting(click)

        XCTAssertTrue(sidebar.isRevealed, "a menu the card opened draws outside it, and its clicks are its own")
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
        outlastTheFade()
        XCTAssertTrue(sidebar.isRevealed, "the pin holds it while the pointer is away")

        let content = try XCTUnwrap(controller.window.contentView)
        let cancel = try XCTUnwrap(
            descendants(of: content).compactMap { $0 as? AppButton }.first { $0.title == "Cancel" })
        cancel.performClick(nil)
        waitUntil(!sidebar.isRevealed, "the queued exit", timeout: Self.landingTimeout)

        XCTAssertFalse(sidebar.isRevealed, "and clearing the pin lets the exit it swallowed finish")
    }

    func test_collapsedColumn_passesClicksThroughToThePanes() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        controller.containerForTesting.layoutSubtreeIfNeeded()
        let inside = NSPoint(x: sidebar.column.bounds.midX, y: sidebar.column.bounds.midY)

        XCTAssertNil(
            sidebar.column.hitTest(sidebar.column.convert(inside, to: controller.containerForTesting)),
            "collapsed, the column is an empty frame over the canvas")

        sidebar.reveal()

        XCTAssertNotNil(
            sidebar.column.hitTest(sidebar.column.convert(inside, to: controller.containerForTesting)),
            "revealed, a click on the card must not reach the pane under it")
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

    private func afterTimers() {
        let done = expectation(description: "the hold and grace fire")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { done.fulfill() }
        wait(for: [done], timeout: 2)
    }

    func test_restingAtTheEdge_revealsAfterTheHold() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        sidebar.edgeReveal.pointerIsInside = { true }

        try enterStrip(sidebar.edgeReveal)
        XCTAssertFalse(sidebar.isRevealed, "a pointer passing the edge must not flash the card")

        afterTimers()

        XCTAssertTrue(sidebar.isRevealed)
    }

    func test_leavingBeforeTheHold_neverReveals() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        sidebar.edgeReveal.pointerIsInside = { true }

        try enterStrip(sidebar.edgeReveal)
        try leaveStripRight(sidebar.edgeReveal)
        afterTimers()

        XCTAssertFalse(sidebar.isRevealed)
    }

    func test_docked_theEdgeNeverArms() throws {
        let controller = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), initialCWD: nil)
        controllers.append(controller)
        controller.mountAndStart()
        let sidebar = controller.sidebarForTesting
        sidebar.edgeReveal.pointerIsInside = { true }
        XCTAssertTrue(sidebar.isDocked)

        try enterStrip(sidebar.edgeReveal)
        afterTimers()

        XCTAssertFalse(sidebar.isRevealed)
    }

    func test_leavingTheCard_hidesItAfterTheGrace() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        sidebar.edgeReveal.pointerIsInside = { false }
        sidebar.reveal()

        try leaveStripRight(sidebar.edgeReveal)
        afterTimers()

        XCTAssertFalse(sidebar.isRevealed)
    }

    func test_focusInsideTheCard_pinsItAgainstAnExit() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        sidebar.edgeReveal.pointerIsInside = { false }
        sidebar.reveal()
        let row = try XCTUnwrap(sidebar.view.rowsForTesting.first)
        row.takeKeyboardFocus()

        try leaveStripRight(sidebar.edgeReveal)
        afterTimers()

        XCTAssertTrue(sidebar.isRevealed, "the card keeps the keyboard it was given")
    }

    func test_anOpenRowMenu_pinsTheCard_andClosingItRechecks() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        sidebar.edgeReveal.pointerIsInside = { false }
        sidebar.reveal()
        sidebar.setHoverCovered(true)

        try leaveStripRight(sidebar.edgeReveal)
        afterTimers()
        XCTAssertTrue(sidebar.isRevealed, "a menu takes the pointer off the card without ending the reveal")

        sidebar.setHoverCovered(false)
        afterTimers()

        XCTAssertFalse(sidebar.isRevealed, "closing it sends no mouse event, so the close has to recheck")
    }

    func test_theHotZone_tracksItsOwnBounds_restingAndGrown() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        let strip = sidebar.edgeReveal.stripForTesting
        controller.containerForTesting.layoutSubtreeIfNeeded()

        XCTAssertEqual(strip.trackingAreas.count, 1)
        XCTAssertEqual(strip.trackingAreas.first?.rect, strip.bounds, "resting, the band is what it tracks")
        let resting = frame(of: strip, in: controller)
        XCTAssertEqual(resting.minX, 0)

        sidebar.reveal()
        controller.containerForTesting.layoutSubtreeIfNeeded()

        let grown = frame(of: strip, in: controller)
        XCTAssertEqual(
            grown.width, Self.gutter + SidebarView.width,
            "revealed, the live region has to span the gutter and the card")
        XCTAssertEqual(
            strip.trackingAreas.first?.rect, strip.bounds,
            "the area has to follow the resize, or the grown region is tracked at its old width")
    }

    func test_overshootingTheWindowEdge_keepsTheCard() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        sidebar.edgeReveal.pointerIsInside = { false }
        sidebar.reveal()
        let strip = sidebar.edgeReveal.stripForTesting

        try leaveStrip(sidebar.edgeReveal, at: NSPoint(x: -6, y: strip.bounds.midY))
        afterTimers()

        XCTAssertTrue(
            sidebar.isRevealed,
            "running off the window's own edge is reaching for the card, not leaving it")
    }

    func test_leavingPastTheCard_putsItAway() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        sidebar.edgeReveal.pointerIsInside = { false }
        sidebar.reveal()

        try leaveStripRight(sidebar.edgeReveal)
        afterTimers()

        XCTAssertFalse(sidebar.isRevealed)
    }

    func test_leavingThroughTheTop_putsItAway() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        sidebar.edgeReveal.pointerIsInside = { false }
        sidebar.reveal()
        let strip = sidebar.edgeReveal.stripForTesting

        try leaveStrip(sidebar.edgeReveal, at: NSPoint(x: -6, y: strip.bounds.maxY + 4))
        afterTimers()

        XCTAssertFalse(sidebar.isRevealed, "a corner exit is still an exit")
    }

    func test_sweepingOffTheWindowEdge_stillReveals() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        sidebar.edgeReveal.pointerIsInside = { false }
        let strip = sidebar.edgeReveal.stripForTesting

        try enterStrip(sidebar.edgeReveal)
        try leaveStrip(sidebar.edgeReveal, at: NSPoint(x: -6, y: strip.bounds.midY))
        afterTimers()

        XCTAssertTrue(
            sidebar.isRevealed,
            "carrying on past the edge mid-hold is still a reach for the card")
    }

    func test_sweepingOffTheTop_cancelsTheHold() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        sidebar.edgeReveal.pointerIsInside = { false }
        let strip = sidebar.edgeReveal.stripForTesting

        try enterStrip(sidebar.edgeReveal)
        try leaveStrip(sidebar.edgeReveal, at: NSPoint(x: -6, y: strip.bounds.maxY + 4))
        afterTimers()

        XCTAssertFalse(sidebar.isRevealed)
    }

    func test_revealing_dimsThePanesFocusBorder_withoutTakingItsKeyboard() throws {
        let controller = try makeCollapsedController()
        controller.handle(.splitVertical)
        let sidebar = controller.sidebarForTesting
        let panel = try pane(in: controller)
        XCTAssertEqual(
            panel.borderForTesting.width, ChromeMetrics.Border.paneFocus,
            "the focused pane shows focus before the card is up")

        sidebar.reveal()

        XCTAssertEqual(panel.borderForTesting.width, ChromeMetrics.Border.width, "the card is what reads as active")
        XCTAssertFalse(sidebar.hasFocus, "hover is a mouse gesture, so Esc still reaches the pane")

        sidebar.hideReveal()

        XCTAssertEqual(panel.borderForTesting.width, ChromeMetrics.Border.paneFocus, "and the pane takes it back")
    }

    func test_revealing_dimsAFocusedDrawersFocusBorder_likeThePanes() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        controller.handle(.toggleBottomDrawer)
        let panel = try XCTUnwrap(controller.focusedPanelForTesting)
        XCTAssertEqual(
            panel.borderForTesting.width, ChromeMetrics.Border.paneFocus,
            "precondition: the drawer shows focus before the card is up")

        sidebar.reveal()

        XCTAssertEqual(panel.borderForTesting.width, ChromeMetrics.Border.width)

        sidebar.hideReveal()

        XCTAssertEqual(panel.borderForTesting.width, ChromeMetrics.Border.paneFocus)
    }

    func test_aModalOnScreen_stopsTheEdgeArming() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        sidebar.edgeReveal.pointerIsInside = { true }

        controller.handle(.openSettings)
        XCTAssertTrue(controller.isModalOverlayOpen)

        try enterStrip(sidebar.edgeReveal)
        afterTimers()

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

    func test_clickingOutsideTheCard_hidesIt_withoutEatingTheClick() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        sidebar.edgeReveal.pointerIsInside = { false }
        sidebar.reveal()
        controller.containerForTesting.layoutSubtreeIfNeeded()

        let strip = sidebar.edgeReveal.stripForTesting
        let outside = strip.convert(NSPoint(x: strip.bounds.maxX + 200, y: strip.bounds.midY), to: nil)
        let click = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: outside, modifierFlags: [], timestamp: 0,
                windowNumber: controller.window.windowNumber, context: nil, eventNumber: 0,
                clickCount: 1, pressure: 1))

        let passedThrough = sidebar.edgeReveal.clickForTesting(click)

        XCTAssertFalse(sidebar.isRevealed, "a click in a pane puts the card away")
        XCTAssertTrue(passedThrough === click, "and the monitor hands the click on to the pane it was aimed at")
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
        outlastTheFade()
        XCTAssertTrue(sidebar.isRevealed, "the pointer never opened it, so its absence does not put it away")

        try pressPeekSidebar(in: controller)

        XCTAssertFalse(sidebar.isRevealed, "a second press puts it away")
    }

    func test_peekSidebarChord_clickingOutsideTheCard_putsItAway() throws {
        let controller = try makePeekableController()
        controller.window.makeKeyAndOrderFront(nil)
        let sidebar = controller.sidebarForTesting
        try pressPeekSidebar(in: controller)
        XCTAssertTrue(sidebar.isRevealed, "premise: the chord floated the card")
        controller.containerForTesting.layoutSubtreeIfNeeded()
        let strip = sidebar.edgeReveal.stripForTesting
        let outside = strip.convert(NSPoint(x: strip.bounds.maxX + 200, y: strip.bounds.midY), to: nil)
        let click = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: outside, modifierFlags: [], timestamp: 0,
                windowNumber: controller.window.windowNumber, context: nil, eventNumber: 0,
                clickCount: 1, pressure: 1))

        _ = sidebar.edgeReveal.clickForTesting(click)

        XCTAssertFalse(sidebar.isRevealed, "a click in a pane puts a peek away, as it does a hover")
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

    func test_clickingInsideTheCard_keepsIt() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        sidebar.edgeReveal.pointerIsInside = { false }
        sidebar.reveal()
        controller.containerForTesting.layoutSubtreeIfNeeded()

        let strip = sidebar.edgeReveal.stripForTesting
        let inside = strip.convert(NSPoint(x: strip.bounds.midX, y: strip.bounds.midY), to: nil)
        let click = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: inside, modifierFlags: [], timestamp: 0,
                windowNumber: controller.window.windowNumber, context: nil, eventNumber: 0,
                clickCount: 1, pressure: 1))

        _ = sidebar.edgeReveal.clickForTesting(click)

        XCTAssertTrue(sidebar.isRevealed, "clicking a row must not dismiss the card under the pointer")
    }

    private func windowButtonsHidden(_ controller: WindowController) -> [Bool] {
        [.closeButton, .miniaturizeButton, .zoomButton].map {
            controller.window.standardWindowButton($0)?.isHidden ?? true
        }
    }

    private func assertWindowButtonsAlignWithTheHeading(
        _ controller: WindowController, _ context: String, line: UInt = #line
    ) throws {
        controller.window.contentView?.layoutSubtreeIfNeeded()
        let rows = controller.sidebarForTesting.view
        let heading = try XCTUnwrap(
            descendants(of: rows).compactMap { $0 as? NSTextField }.first { $0.stringValue == "Workspaces" })
        let headingSuperview = try XCTUnwrap(heading.superview)
        let headingFrame = headingSuperview.convert(heading.alignmentRect(forFrame: heading.frame), to: nil)
        let rowsFrame = rows.convert(rows.bounds, to: nil)
        let buttons = try [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].map {
            let button = try XCTUnwrap(controller.window.standardWindowButton($0))
            return button.convert(button.bounds, to: nil)
        }
        XCTAssertEqual(buttons[0].minX, headingFrame.minX, accuracy: 0.5, "\(context): leading edge", line: line)
        for button in buttons {
            XCTAssertEqual(
                button.midY, rowsFrame.maxY - SidebarView.windowButtonCenterY, accuracy: 0.5,
                "\(context): centered in the strip above the heading", line: line)
        }
        for (left, right) in zip(buttons, buttons.dropFirst()) {
            XCTAssertGreaterThan(right.minX, left.maxX, "\(context): the buttons sit apart", line: line)
        }
    }

    func test_windowButtons_alignWithTheHeading_dockedRevealedAndThroughAResize() throws {
        let controller = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), initialCWD: nil)
        controllers.append(controller)
        controller.mountAndStart()
        let sidebar = controller.sidebarForTesting
        try assertWindowButtonsAlignWithTheHeading(controller, "docked")

        try click(sidebar.liveToggleForTesting)
        sidebar.reveal()
        awaitTheColumnLanding(sidebar)
        try assertWindowButtonsAlignWithTheHeading(controller, "revealed")

        var frame = controller.window.frame
        frame.size.width += 40
        frame.size.height += 40
        controller.window.setFrame(frame, display: true)
        try assertWindowButtonsAlignWithTheHeading(controller, "revealed, resized")

        try click(sidebar.liveToggleForTesting)
        XCTAssertTrue(sidebar.isDocked)
        try assertWindowButtonsAlignWithTheHeading(controller, "docked from the card")
    }

    func test_windowButtons_showDocked_hideCollapsed_andArriveWithTheRevealedCard() throws {
        let controller = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), initialCWD: nil)
        controllers.append(controller)
        controller.mountAndStart()
        let sidebar = controller.sidebarForTesting
        XCTAssertEqual(windowButtonsHidden(controller), [false, false, false], "docked")

        try click(sidebar.liveToggleForTesting)
        XCTAssertEqual(windowButtonsHidden(controller), [true, true, true], "collapsed")

        sidebar.reveal()
        XCTAssertEqual(windowButtonsHidden(controller), [false, false, false], "they arrive with the card")
        awaitTheColumnLanding(sidebar)
        XCTAssertTrue(sidebar.column.isFloating, "premise: the card is dressed")

        sidebar.hideReveal()
        awaitTheColumnUndressed(sidebar)
        XCTAssertEqual(windowButtonsHidden(controller), [true, true, true], "the card leaving takes them along")
    }

    func test_windowButtons_travelWithTheDockingSlide_fromItsStart() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        Motion.isReduceMotionEnabled = { false }

        try click(sidebar.liveToggleForTesting)
        XCTAssertEqual(windowButtonsHidden(controller), [false, false, false], "on screen as the slide starts")

        awaitTheColumnLanding(sidebar)
        awaitTheWindowButtonsLanding(controller)
        try assertWindowButtonsAlignWithTheHeading(controller, "landed")
    }

    func test_windowButtons_slideInWithTheRevealedCard_fromPastTheWindowsEdge() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        Motion.isReduceMotionEnabled = { false }

        sidebar.reveal()

        let close = try XCTUnwrap(controller.window.standardWindowButton(.closeButton))
        let slide = try XCTUnwrap(
            close.layer?.animation(forKey: HostWindow.slideKey) as? CABasicAnimation, "the buttons move with the card")
        let from = try XCTUnwrap((slide.fromValue as? NSValue)?.sizeValue)
        XCTAssertLessThan(from.width, -SidebarView.width, "they start parked past the window's edge, as the card does")
        awaitTheColumnLanding(sidebar)
        awaitTheWindowButtonsLanding(controller)
        try assertWindowButtonsAlignWithTheHeading(controller, "landed")
    }

    func test_dockingTheRevealedCard_slidesTheButtons_withoutFadingThemOut() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        sidebar.reveal()
        awaitTheColumnLanding(sidebar)
        Motion.isReduceMotionEnabled = { false }

        try click(sidebar.liveToggleForTesting)

        let close = try XCTUnwrap(controller.window.standardWindowButton(.closeButton))
        XCTAssertNotNil(close.layer?.animation(forKey: HostWindow.slideKey), "they move to the docked spot")
        XCTAssertNil(close.layer?.animation(forKey: HostWindow.fadeKey), "already on screen, so no fade to flash")
    }

    func test_windowButtons_returnToTheHeading_afterAppKitLaysTheTitlebarOutAgain() throws {
        let controller = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), initialCWD: nil)
        controllers.append(controller)
        controller.mountAndStart()
        let close = try XCTUnwrap(controller.window.standardWindowButton(.closeButton))
        for name in [NSWindow.didExitFullScreenNotification, NSWindow.didDeminiaturizeNotification] {
            close.setFrameOrigin(.zero)
            NotificationCenter.default.post(name: name, object: controller.window)
            try assertWindowButtonsAlignWithTheHeading(controller, name.rawValue)
        }
    }

    func test_aMoveMidSlide_dropsTheSlideInFlight() throws {
        let controller = try makeCollapsedController()
        let sidebar = controller.sidebarForTesting
        Motion.isReduceMotionEnabled = { false }
        sidebar.reveal()
        let close = try XCTUnwrap(controller.window.standardWindowButton(.closeButton))
        XCTAssertNotNil(close.layer?.animation(forKey: HostWindow.slideKey), "premise: the buttons are sliding in")

        sidebar.reapplyChromeLayout()

        XCTAssertNil(close.layer?.animation(forKey: HostWindow.slideKey), "an instant move takes them straight there")
        XCTAssertNil(close.layer?.animation(forKey: HostWindow.fadeKey))
    }

    func test_windowButtons_stayHiddenWithoutWindowChrome_andTheRowsTakeTheirStrip() throws {
        var config = GeneralConfig.current
        config.windowChrome = false
        GeneralConfig.setCurrentForTesting(config)
        let controller = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), initialCWD: nil)
        controllers.append(controller)
        controller.mountAndStart()
        controller.window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertTrue(controller.sidebarForTesting.isDocked)
        XCTAssertEqual(windowButtonsHidden(controller), [true, true, true])
        let rows = controller.sidebarForTesting.view
        let heading = try XCTUnwrap(
            descendants(of: rows).compactMap { $0 as? NSTextField }.first { $0.stringValue == "Workspaces" })
        let headingSuperview = try XCTUnwrap(heading.superview)
        XCTAssertLessThan(
            rows.convert(rows.bounds, to: nil).maxY - headingSuperview.convert(heading.frame, to: nil).maxY,
            SidebarView.windowButtonStripHeight, "no empty strip left above the heading")
    }

    func test_thePanes_startOneGutterFromTheTop_underWindowChrome() throws {
        let controller = try makeCollapsedController()
        let height = controller.containerForTesting.bounds.height
        let tile = frame(of: try pane(in: controller), in: controller)
        XCTAssertEqual(height - tile.maxY, Self.gutter, "no header row reserved for the window buttons")
    }
}
