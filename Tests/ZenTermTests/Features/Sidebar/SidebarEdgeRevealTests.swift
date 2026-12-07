import AppKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class SidebarEdgeRevealTests: XCTestCase {
    private static let gutter: CGFloat = 20
    private static let timing = SidebarEdgeReveal.Timing(holdDelay: 3, exitGrace: 5)
    private static let card = NSRect(x: 20, y: 20, width: SidebarView.width, height: 700)

    private let clock = ManualClock()
    private var originalConfig: GeneralConfig!
    private var container: NSView!
    private var reveal: SidebarEdgeReveal!
    private var pointerIsInside = false
    private var isSuppressed = false
    private var isPinned = false
    private var clickOutsideBelongsToTheCard = false

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalConfig = GeneralConfig.current
        var config = GeneralConfig.builtIn
        config.windowGutter = Self.gutter
        GeneralConfig.setCurrentForTesting(config)
        container = NSView(frame: NSRect(x: 0, y: 0, width: 1200, height: 800))
        reveal = SidebarEdgeReveal(timing: Self.timing, clock: clock)
        reveal.pointerIsInside = { [unowned self] in pointerIsInside }
        reveal.isSuppressed = { [unowned self] in isSuppressed }
        reveal.isPinned = { [unowned self] in isPinned }
        reveal.clickOutsideBelongsToTheCard = { [unowned self] in clickOutsideBelongsToTheCard }
        reveal.cardFrameInWindow = { Self.card }
        reveal.onReveal = { [unowned self] in reveal.setRevealed(true) }
        reveal.onHide = { [unowned self] in reveal.setRevealed(false) }
        reveal.install(in: container)
        container.layoutSubtreeIfNeeded()
    }

    override func tearDownWithError() throws {
        reveal.shutdown()
        reveal = nil
        container = nil
        GeneralConfig.setCurrentForTesting(originalConfig)
        try super.tearDownWithError()
    }

    private var strip: NSView { reveal.stripForTesting }

    private func enterStrip() throws {
        strip.mouseEntered(with: try enterExitEvent(.mouseEntered, at: .zero))
    }

    private func leaveStrip(at point: NSPoint) throws {
        strip.mouseExited(with: try enterExitEvent(.mouseExited, at: strip.convert(point, to: nil)))
    }

    private func leaveStripPastTheCard() throws {
        try leaveStrip(at: NSPoint(x: strip.bounds.maxX + 4, y: strip.bounds.midY))
    }

    private func leaveStripOffTheWindowEdge() throws {
        try leaveStrip(at: NSPoint(x: -6, y: strip.bounds.midY))
    }

    private func leaveStripThroughTheTopCorner() throws {
        try leaveStrip(at: NSPoint(x: -6, y: strip.bounds.maxY + 4))
    }

    private func enterExitEvent(_ type: NSEvent.EventType, at location: NSPoint) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.enterExitEvent(
                with: type, location: location, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                eventNumber: 0, trackingNumber: 0, userData: nil))
    }

    private func click(at location: NSPoint) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: location, modifierFlags: [], timestamp: 0, windowNumber: 0,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    private func outlastTheHold() { clock.advance(by: Self.timing.holdDelay) }

    private func outlastTheExitGrace() { clock.advance(by: Self.timing.exitGrace) }

    func test_restingAtTheEdge_revealsOnceTheHoldDelayPasses() throws {
        pointerIsInside = true

        try enterStrip()
        clock.advance(by: Self.timing.holdDelay - 0.01)
        XCTAssertFalse(reveal.isRevealed, "a pointer passing the edge must not flash the card")

        clock.advance(by: 0.01)

        XCTAssertTrue(reveal.isRevealed)
    }

    func test_leavingBeforeTheHold_neverReveals() throws {
        pointerIsInside = true

        try enterStrip()
        try leaveStripPastTheCard()
        outlastTheHold()

        XCTAssertFalse(reveal.isRevealed)
    }

    func test_aPointerThatLeftBeforeTheHoldFired_neverReveals() throws {
        pointerIsInside = true
        try enterStrip()
        pointerIsInside = false

        outlastTheHold()

        XCTAssertFalse(reveal.isRevealed, "the exit event can be lost, so the hold asks where the pointer is")
    }

    func test_anEnterWhileSuppressed_armsNoHold() throws {
        pointerIsInside = true
        isSuppressed = true

        try enterStrip()
        isSuppressed = false
        outlastTheHold()

        XCTAssertFalse(reveal.isRevealed, "tracking is geometric, so whatever covers the strip does not stop the enter")
    }

    func test_suppressedAfterTheHoldBegan_neverReveals() throws {
        pointerIsInside = true
        try enterStrip()
        isSuppressed = true

        outlastTheHold()

        XCTAssertFalse(reveal.isRevealed)
    }

    func test_aMoveInsideTheStrip_armsTheHoldAnEnterNeverDid() throws {
        pointerIsInside = true

        let move = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                eventNumber: 0, clickCount: 0, pressure: 0))
        strip.mouseMoved(with: move)
        outlastTheHold()

        XCTAssertTrue(reveal.isRevealed, "AppKit drops the enter for a pointer that arrives in the resize band")
    }

    func test_recheckWithThePointerAtTheEdge_armsTheReveal() {
        pointerIsInside = true

        reveal.recheck()
        outlastTheHold()

        XCTAssertTrue(reveal.isRevealed, "an activated window sends no enter for a pointer that never left")
    }

    func test_leavingTheCard_hidesItOnceTheExitGracePasses() throws {
        reveal.setRevealed(true)

        try leaveStripPastTheCard()
        clock.advance(by: Self.timing.exitGrace - 0.01)
        XCTAssertTrue(reveal.isRevealed, "the grace forgives a pointer that slips off the card")

        clock.advance(by: 0.01)

        XCTAssertFalse(reveal.isRevealed)
    }

    func test_comingBackWithinTheGrace_keepsTheCard() throws {
        reveal.setRevealed(true)
        try leaveStripPastTheCard()

        try enterStrip()
        outlastTheExitGrace()

        XCTAssertTrue(reveal.isRevealed)
    }

    func test_aPinnedCard_holdsAgainstAnExit_andRecheckingOnceUnpinnedPutsItAway() throws {
        reveal.setRevealed(true)
        isPinned = true

        try leaveStripPastTheCard()
        outlastTheExitGrace()
        XCTAssertTrue(reveal.isRevealed, "a pin takes the pointer off the card without ending the reveal")

        isPinned = false
        reveal.recheck()
        outlastTheExitGrace()

        XCTAssertFalse(reveal.isRevealed, "clearing a pin sends no mouse event, so the recheck has to hide it")
    }

    func test_recheckingAPinnedCard_cancelsTheExitAlreadyQueued() throws {
        reveal.setRevealed(true)
        try leaveStripPastTheCard()
        isPinned = true
        reveal.recheck()
        isPinned = false

        outlastTheExitGrace()

        XCTAssertTrue(reveal.isRevealed, "the pin swallowed that exit, and only a new recheck queues another")
    }

    func test_overshootingTheWindowEdge_keepsTheCard() throws {
        reveal.setRevealed(true)

        try leaveStripOffTheWindowEdge()
        outlastTheExitGrace()
        reveal.recheck()
        outlastTheExitGrace()

        XCTAssertTrue(reveal.isRevealed, "running off the window's own edge is reaching for the card, not leaving it")
    }

    func test_leavingThroughTheTopCorner_putsTheCardAway() throws {
        reveal.setRevealed(true)

        try leaveStripThroughTheTopCorner()
        outlastTheExitGrace()

        XCTAssertFalse(reveal.isRevealed, "a corner exit is still an exit")
    }

    func test_sweepingOffTheWindowEdge_stillReveals() throws {
        try enterStrip()
        try leaveStripOffTheWindowEdge()
        outlastTheHold()

        XCTAssertTrue(reveal.isRevealed, "carrying on past the edge mid-hold is still a reach for the card")
    }

    func test_sweepingOffTheTopCorner_cancelsTheHold() throws {
        try enterStrip()
        try leaveStripThroughTheTopCorner()
        outlastTheHold()

        XCTAssertFalse(reveal.isRevealed)
    }

    func test_clickingOutsideTheCard_hidesIt_andHandsTheClickOn() throws {
        reveal.setRevealed(true)
        let click = try click(at: NSPoint(x: Self.card.maxX + 200, y: Self.card.midY))

        let passedThrough = reveal.clickForTesting(click)

        XCTAssertFalse(reveal.isRevealed, "a click in a pane puts the card away")
        XCTAssertTrue(passedThrough === click, "and the monitor hands the click on to the pane it was aimed at")
    }

    func test_clickingAboveTheCard_insideTheGrownStrip_hidesIt() throws {
        reveal.setRevealed(true)
        container.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(strip.frame.maxY, Self.card.maxY, "premise: the grown strip stands taller than the card")

        _ = reveal.clickForTesting(try click(at: NSPoint(x: Self.card.midX, y: Self.card.maxY + 4)))

        XCTAssertFalse(reveal.isRevealed, "the title bar is not the card, however far the hot zone reaches")
    }

    func test_clickingInsideTheCard_keepsIt() throws {
        reveal.setRevealed(true)

        _ = reveal.clickForTesting(try click(at: NSPoint(x: Self.card.midX, y: Self.card.midY)))

        XCTAssertTrue(reveal.isRevealed, "clicking a row must not dismiss the card under the pointer")
    }

    func test_aClickOutsideThatBelongsToTheCard_keepsIt() throws {
        reveal.setRevealed(true)
        clickOutsideBelongsToTheCard = true

        _ = reveal.clickForTesting(try click(at: NSPoint(x: Self.card.maxX + 60, y: Self.card.midY)))

        XCTAssertTrue(reveal.isRevealed, "a menu the card opened draws outside it, and its clicks are its own")
    }

    func test_aClickPutsTheCardAway_evenWhilePinned() throws {
        reveal.setRevealed(true)
        isPinned = true

        _ = reveal.clickForTesting(try click(at: NSPoint(x: Self.card.maxX + 200, y: Self.card.midY)))

        XCTAssertFalse(reveal.isRevealed, "a pin holds the card against the pointer leaving, not against a click")
    }

    func test_theTrackedRegion_growsOverTheGutterAndTheCard_andFollowsALiveGutterChange() {
        reveal.setRevealed(true)

        XCTAssertEqual(strip.frame.minX, 0)
        XCTAssertEqual(strip.frame.width, Self.gutter + SidebarView.width)
        XCTAssertEqual(
            strip.trackingAreas.map(\.rect), [strip.bounds],
            "the area has to follow the resize, or the grown region is tracked at its old width")

        var config = GeneralConfig.builtIn
        config.windowGutter = Self.gutter * 2
        GeneralConfig.setCurrentForTesting(config)
        reveal.reapplyLiveRegion()

        XCTAssertEqual(strip.frame.width, Self.gutter * 2 + SidebarView.width)
        XCTAssertEqual(strip.trackingAreas.map(\.rect), [strip.bounds])
    }

    func test_hidingTheCard_cancelsAHoldAndAnExitStillQueued() throws {
        reveal.setRevealed(true)
        try leaveStripPastTheCard()

        reveal.setRevealed(false)

        XCTAssertFalse(clock.hasPendingWork)
    }
}
