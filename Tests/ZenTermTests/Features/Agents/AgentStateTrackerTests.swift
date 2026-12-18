import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

final class AgentStateTrackerTests: XCTestCase {
    private let id = SurfaceIDs.mint()
    private let clock = ManualClock()

    private func makeTracker() -> AgentStateTracker {
        AgentStateTracker(clock: clock)
    }

    private func working(_ rule: String = "codex_title_working") -> AgentStateEngine.Outcome {
        .matched(.working, ruleID: rule)
    }

    func test_theShellsTitle_isRemembered_afterTheAgentSetsItsOwn() {
        let tracker = makeTracker()
        tracker.noteTitle("foo --resume", of: id, byShell: true)
        XCTAssertEqual(tracker.shellTitle(of: id), "foo --resume")

        tracker.noteTitle("Fix login - foo", of: id)
        XCTAssertEqual(tracker.title(of: id), "Fix login - foo")
        XCTAssertEqual(tracker.shellTitle(of: id), "foo --resume")
    }

    func test_aReportingAgentsTitle_isNeverTheShells() {
        let tracker = makeTracker()
        tracker.noteStatus(TerminalProgramStatus(state: .working, app: "foo"), of: id)
        tracker.noteTitle("Fix login - foo", of: id, byShell: true)
        XCTAssertNil(tracker.shellTitle(of: id))
    }

    func test_anUnchangedState_publishesNothing_howeverManyEventsArrive() {
        let tracker = makeTracker()
        XCTAssertEqual(tracker.publish(id, working()), .working)

        for _ in 0..<50 {
            XCTAssertNil(tracker.publish(id, working()))
        }
    }

    func test_aDroppedSpinnerFrame_isHeld_ratherThanEndingTheTurn() {
        let tracker = makeTracker()
        _ = tracker.publish(id, working())

        XCTAssertNil(tracker.publish(id, .fallback), "one unmatched frame is not a finished turn")
        XCTAssertTrue(tracker.isHoldingIdle(id))

        clock.advance(by: 0.1)
        XCTAssertNil(tracker.publish(id, working()), "the spinner came back, so nothing changed")
        XCTAssertFalse(tracker.isHoldingIdle(id))
    }

    func test_aRealTurnEnd_landsOnceTheHoldElapses() {
        let tracker = makeTracker()
        _ = tracker.publish(id, working())
        XCTAssertNil(tracker.publish(id, .fallback))

        clock.advance(by: AgentStateTracker.idleHold)
        XCTAssertEqual(tracker.publish(id, .fallback), .idle)
        XCTAssertFalse(tracker.isHoldingIdle(id))
    }

    func test_aHeldTurnEnd_isRecheckedOnceTheHoldElapses_unlessTheSpinnerCameBack() {
        let tracker = makeTracker()
        _ = tracker.publish(id, working())
        _ = tracker.publish(id, .fallback)
        var rechecks = 0
        tracker.onIdleHoldEnd(of: id) { rechecks += 1 }

        clock.advance(by: AgentStateTracker.idleHold / 2)
        XCTAssertEqual(rechecks, 0, "nothing is rechecked mid-hold")
        clock.advance(by: AgentStateTracker.idleHold / 2)
        XCTAssertEqual(rechecks, 1, "a quiet agent is rechecked as its hold ends")

        let other = SurfaceIDs.mint()
        _ = tracker.publish(other, working())
        _ = tracker.publish(other, .fallback)
        tracker.onIdleHoldEnd(of: other) { rechecks += 1 }
        _ = tracker.publish(other, working())
        clock.advance(by: AgentStateTracker.idleHold)
        XCTAssertEqual(rechecks, 1, "a hold the spinner ended needs no recheck")
    }

    func test_aRuleThatSaysIdle_needsNoHold() {
        let tracker = makeTracker()
        _ = tracker.publish(id, working())

        XCTAssertEqual(
            tracker.publish(id, .matched(.idle, ruleID: "progress_idle")), .idle,
            "positive evidence of idle is not a flicker")
    }

    func test_blocked_isNeverHeld() {
        let tracker = makeTracker()
        _ = tracker.publish(id, working())

        XCTAssertEqual(tracker.publish(id, .matched(.blocked, ruleID: "codex_title_blocked")), .blocked)
    }

    func test_aDroppedSurface_startsOver() {
        let tracker = makeTracker()
        _ = tracker.publish(id, working())
        tracker.noteTitle(AgentTitleFixtures.codexWorking[0], of: id)
        tracker.noteProgress("4;3", of: id)

        tracker.drop(id)

        XCTAssertEqual(tracker.state(of: id), .idle)
        XCTAssertEqual(tracker.title(of: id), "")
        XCTAssertEqual(tracker.progress(of: id), AgentRules.clearedProgress)
        XCTAssertEqual(tracker.publish(id, working()), .working)
    }
}
