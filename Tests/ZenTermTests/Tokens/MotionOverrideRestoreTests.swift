import AppKit
import XCTest

@testable import ZenTerm

final class MotionOverrideRestoreTests: XCTestCase {
    func test_teardownRestoresTheOverrideTheCaseInherited() throws {
        let original = Motion.isReduceMotionEnabled
        defer { Motion.isReduceMotionEnabled = original }

        var inheritedReads = 0
        Motion.isReduceMotionEnabled = {
            inheritedReads += 1
            return true
        }
        let windowCase = WindowTestCase()
        Motion.isReduceMotionEnabled = { false }

        try windowCase.tearDownWithError()

        let before = inheritedReads
        _ = Motion.isReduceMotionEnabled()
        XCTAssertEqual(
            inheritedReads, before + 1,
            "a window case's pin outlived it, so the next suite reads a closure it never set")
    }

    func test_setUpPinsReduceMotionOn_andTeardownGivesBackTheCasesOwnReader() throws {
        let original = Motion.isReduceMotionEnabled
        defer { Motion.isReduceMotionEnabled = original }
        Motion.isReduceMotionEnabled = { false }
        let windowCase = WindowTestCase()

        try windowCase.setUpWithError()
        let pinned = Motion.isReduceMotionEnabled()
        try windowCase.tearDownWithError()

        XCTAssertTrue(pinned, "a window suite that never pins it would run real Core Animation")
        XCTAssertFalse(Motion.isReduceMotionEnabled())
    }

    func test_setUpHoldsEachLanding_untilTheCaseLandsIt_andTeardownLetsThemRunAgain() throws {
        let windowCase = WindowTestCase()
        var held = 0
        var live = 0

        try windowCase.setUpWithError()
        Motion.landing { held += 1 }()
        let heldBeforeLanding = held
        windowCase.landings.land()
        try windowCase.tearDownWithError()
        Motion.landing { live += 1 }()

        XCTAssertEqual(heldBeforeLanding, 0, "a window test's motion waits for it to land")
        XCTAssertEqual(held, 1)
        XCTAssertEqual(live, 1, "a landing hold outlived its case")
    }

    func test_teardownLetsGoOfLandingsTheCaseNeverLanded() throws {
        let windowCase = WindowTestCase()
        weak var captured: NSObject?

        try windowCase.setUpWithError()
        autoreleasepool {
            let owner = NSObject()
            captured = owner
            _ = Motion.landing { _ = owner }
        }
        try windowCase.tearDownWithError()

        XCTAssertNil(captured, "an unlanded completion kept what it captured alive for the rest of the run")
    }
}
