import AppKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class SidebarControllerRevealTests: XCTestCase {
    private static let gutter: CGFloat = 20

    private let clock = ManualClock()
    private let landings = MotionLandings()
    private let originalReduceMotion = Motion.isReduceMotionEnabled
    private let originalLanding = Motion.landing
    private var originalConfig: GeneralConfig!
    private var container: NSView!
    private var sidebars: [SidebarController] = []
    private var dockSuite: String?
    private var originalDockMemory: SidebarDockMemory?

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalConfig = GeneralConfig.current
        var config = GeneralConfig.builtIn
        config.windowGutter = Self.gutter
        GeneralConfig.setCurrentForTesting(config)
        Motion.isReduceMotionEnabled = { true }
        Motion.landing = landings.hold
        container = NSView(frame: NSRect(x: 0, y: 0, width: 1200, height: 800))
    }

    override func tearDownWithError() throws {
        SidebarController.resetLastChoiceForTesting()
        if let originalDockMemory { SidebarDockMemory.shared = originalDockMemory }
        if let dockSuite { UserDefaults().removePersistentDomain(forName: dockSuite) }
        for sidebar in sidebars { sidebar.shutdown() }
        sidebars = []
        container = nil
        landings.discard()
        Motion.isReduceMotionEnabled = originalReduceMotion
        Motion.landing = originalLanding
        GeneralConfig.setCurrentForTesting(originalConfig)
        try super.tearDownWithError()
    }

    private func makeSidebar(docked: Bool? = false) -> SidebarController {
        let tabBar = TabBarView(onSelect: { _ in }, onClose: { _ in }, onRename: { _ in })
        let sidebar = SidebarController(
            onPalette: {}, onSettings: {}, onToggle: {}, onActivate: { _ in }, onNewWorktree: { _ in },
            onRenameWorkspace: { _ in }, onCloseWorkspace: { _ in }, onAdd: {}, docked: docked, revealClock: clock)
        sidebars.append(sidebar)
        tabBar.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(tabBar)
        sidebar.install(in: container, besideTabBar: tabBar)
        NSLayoutConstraint.activate([
            tabBar.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            tabBar.heightAnchor.constraint(equalToConstant: TabBarView.height),
            tabBar.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
        sidebar.edgeReveal.isSuppressed = { false }
        sidebar.edgeReveal.pointerIsInside = { false }
        container.layoutSubtreeIfNeeded()
        return sidebar
    }

    private func pointInContainer(atTheCenterOf view: NSView) -> NSPoint {
        container.layoutSubtreeIfNeeded()
        return view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: container)
    }

    private func leaveTheCard(of sidebar: SidebarController) throws {
        let strip = sidebar.edgeReveal.stripForTesting
        let outside = strip.convert(NSPoint(x: strip.bounds.maxX + 4, y: strip.bounds.midY), to: nil)
        let exit = try XCTUnwrap(
            NSEvent.enterExitEvent(
                with: .mouseExited, location: outside, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                eventNumber: 0, trackingNumber: 0, userData: nil))
        strip.mouseExited(with: exit)
        clock.advance(by: SidebarEdgeReveal.Timing().exitGrace)
    }

    private func storedDockDefaults() throws -> UserDefaults {
        let suite = "zenterm-sidebar-dock-\(UUID().uuidString)"
        dockSuite = suite
        originalDockMemory = SidebarDockMemory.shared
        return try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    func test_toggling_storesTheChoiceForTheNextLaunch() throws {
        let defaults = try storedDockDefaults()
        SidebarDockMemory.shared = SidebarDockMemory(defaults: defaults)
        let sidebar = makeSidebar(docked: true)

        sidebar.toggle(holding: [], in: container)
        XCTAssertEqual(defaults.object(forKey: SidebarDockMemory.key) as? Bool, false)

        sidebar.toggle(holding: [], in: container)
        XCTAssertEqual(defaults.object(forKey: SidebarDockMemory.key) as? Bool, true)
    }

    func test_aWindowWithNoRestoredState_opensAsTheLastLaunchLeftIt() throws {
        let defaults = try storedDockDefaults()
        defaults.set(false, forKey: SidebarDockMemory.key)
        SidebarDockMemory.shared = SidebarDockMemory(defaults: defaults)

        XCTAssertFalse(makeSidebar(docked: nil).isDocked)
        XCTAssertTrue(makeSidebar(docked: true).isDocked, "a restored window keeps its own state")
    }

    func test_reveal_neverChangesTheDockedChoice() {
        let sidebar = makeSidebar()

        sidebar.reveal()
        XCTAssertFalse(sidebar.isDocked)
        XCTAssertTrue(sidebar.isRevealed, "premise: there is a card to put away")

        sidebar.hideReveal()
        landings.land()

        XCTAssertFalse(sidebar.column.isFloating, "the column sheds the card once the fade lands")
        XCTAssertFalse(sidebar.isDocked)
        XCTAssertFalse(sidebar.isRevealed)
    }

    func test_docked_aHoldThatFires_revealsNothing() {
        let sidebar = makeSidebar(docked: true)
        sidebar.edgeReveal.pointerIsInside = { true }

        sidebar.edgeReveal.recheck()
        clock.advance(by: SidebarEdgeReveal.Timing().holdDelay)

        XCTAssertFalse(sidebar.isRevealed)
    }

    func test_theEdgeHold_floatsTheCard_andLeavingItPutsItAway() throws {
        let sidebar = makeSidebar()
        var pointerIsInside = true
        sidebar.edgeReveal.pointerIsInside = { pointerIsInside }

        sidebar.edgeReveal.recheck()
        clock.advance(by: SidebarEdgeReveal.Timing().holdDelay)
        XCTAssertTrue(sidebar.isRevealed)
        XCTAssertTrue(sidebar.column.isFloating)

        pointerIsInside = false
        try leaveTheCard(of: sidebar)

        XCTAssertFalse(sidebar.isRevealed)
    }

    func test_dockingARevealedCard_landsDocked() {
        let sidebar = makeSidebar()
        sidebar.reveal()

        sidebar.toggle(holding: [], in: container)

        XCTAssertTrue(sidebar.isDocked)
        XCTAssertFalse(sidebar.isRevealed)
    }

    func test_aHoldThatFiresMidCollapse_isRefused_soTheSlideKeepsTheColumn() {
        Motion.isReduceMotionEnabled = { false }
        let sidebar = makeSidebar(docked: true)

        sidebar.toggle(holding: [], in: container)
        sidebar.reveal()

        XCTAssertFalse(sidebar.isRevealed, "the slide owns the column until it lands")
        landings.land()
        XCTAssertTrue(sidebar.view.isHidden, "the collapse lands")
        XCTAssertFalse(sidebar.column.isFloating, "so the slide's completion never strips a card's chrome")
    }

    func test_theCardStopsTakingClicks_theMomentItStartsLeaving() throws {
        let sidebar = makeSidebar()
        sidebar.reveal()
        let onTheCard = pointInContainer(atTheCenterOf: sidebar.column)
        XCTAssertNotNil(sidebar.column.hitTest(onTheCard), "the card takes its own clicks while it is up")

        sidebar.hideReveal()

        XCTAssertNil(
            sidebar.column.hitTest(onTheCard), "a card fading out must not swallow the click meant for the pane")
    }

    func test_collapsedColumn_passesClicksThroughToThePanes() {
        let sidebar = makeSidebar()
        let onTheColumn = pointInContainer(atTheCenterOf: sidebar.column)

        XCTAssertNil(sidebar.column.hitTest(onTheColumn), "collapsed, the column is an empty frame over the canvas")

        sidebar.reveal()

        XCTAssertNotNil(
            sidebar.column.hitTest(pointInContainer(atTheCenterOf: sidebar.column)),
            "revealed, a click on the card must not reach the pane under it")
    }

    func test_anOpenRowMenu_pinsTheCard_andClosingItPutsItAway() throws {
        let sidebar = makeSidebar()
        sidebar.reveal()
        sidebar.setHoverCovered(true)

        try leaveTheCard(of: sidebar)
        XCTAssertTrue(sidebar.isRevealed, "a menu takes the pointer off the card without ending the reveal")

        sidebar.setHoverCovered(false)
        clock.advance(by: SidebarEdgeReveal.Timing().exitGrace)

        XCTAssertFalse(sidebar.isRevealed, "closing it sends no mouse event, so the close has to recheck")
    }

    func test_aConfirmOverTheCard_pinsIt() throws {
        let sidebar = makeSidebar()
        sidebar.isPinnedExternally = { true }
        sidebar.reveal()

        try leaveTheCard(of: sidebar)

        XCTAssertTrue(sidebar.isRevealed)
    }

    func test_aClickOutsideTheCard_whileItsMenuIsOpen_keepsIt() throws {
        let sidebar = makeSidebar()
        sidebar.reveal()
        sidebar.setHoverCovered(true)
        let card = sidebar.column.convert(sidebar.column.bounds, to: nil)
        let click = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: NSPoint(x: card.maxX + 60, y: card.midY), modifierFlags: [],
                timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))

        _ = sidebar.edgeReveal.clickForTesting(click)

        XCTAssertTrue(sidebar.isRevealed, "a menu the card opened draws outside it, and its clicks are its own")
    }

    func test_aPeek_outlastsThePointersAbsence_andAClickOutsidePutsItAway() throws {
        let sidebar = makeSidebar()

        sidebar.togglePeek()
        XCTAssertTrue(sidebar.isRevealed)
        XCTAssertFalse(sidebar.hasFocus, "a peek is a look, so the pane keeps typing")
        try leaveTheCard(of: sidebar)
        XCTAssertTrue(sidebar.isRevealed, "the pointer never opened it, so its absence does not put it away")

        let card = sidebar.column.convert(sidebar.column.bounds, to: nil)
        let click = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: NSPoint(x: card.maxX + 200, y: card.midY), modifierFlags: [],
                timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        _ = sidebar.edgeReveal.clickForTesting(click)

        XCTAssertFalse(sidebar.isRevealed, "a click in a pane puts a peek away, as it does a hover")
    }

    func test_aSecondPeek_putsTheCardAway() {
        let sidebar = makeSidebar()
        sidebar.togglePeek()

        sidebar.togglePeek()

        XCTAssertFalse(sidebar.isRevealed)
    }

    func test_aLiveGutterChange_movesTheHotZoneWithTheCard() {
        let sidebar = makeSidebar()
        sidebar.reveal()

        var config = GeneralConfig.builtIn
        config.windowGutter = Self.gutter * 2
        GeneralConfig.setCurrentForTesting(config)
        sidebar.reapplyChromeLayout()

        XCTAssertEqual(
            sidebar.edgeReveal.stripForTesting.frame.width, Self.gutter * 2 + SidebarView.width,
            "the live region is the card grown to the window, so it moves when the gutter does")
    }
}
