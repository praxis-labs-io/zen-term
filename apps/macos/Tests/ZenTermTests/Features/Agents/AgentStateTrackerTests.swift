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

    func test_theRestingTitle_outlastsAWorkingOne_untilTheAgentLeaves() {
        let tracker = makeTracker()
        tracker.noteTitle("Fix login - foo", of: id)
        tracker.noteTitle("⠸ - Thinking - Fix login - foo", of: id)
        XCTAssertEqual(tracker.restingTitle(of: id), "Fix login - foo")

        tracker.noteTitle("foo", of: id)
        XCTAssertEqual(tracker.restingTitle(of: id), "foo", "a new session has no task yet")

        tracker.drop(id)
        XCTAssertNil(tracker.restingTitle(of: id))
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

    func test_progressFromBeforeTheAgentHadAName_readsWorkingOnceItDoes() {
        let tracker = makeTracker()
        tracker.noteProgress("4;3", of: id)
        tracker.trackProgress { _ in true }

        XCTAssertEqual(tracker.publish(id, tracker.outcome(of: id, agentName: "claude")), .working)
    }

    func test_anIdleAgent_turnsWorkingAgain_fromProgressAlone() {
        let tracker = makeTracker()
        var published: [AgentSignalState?] = []
        for progress in ["4;3", "4;0", "4;3"] {
            tracker.noteProgress(progress, of: id)
            published.append(tracker.publish(id, tracker.outcome(of: id, agentName: "opencode")))
        }

        XCTAssertEqual(published, [.working, .idle, .working])
    }

    func test_progressEndsWithTheProgramThatSentIt_soTheNextAgentInThePaneStartsIdle() {
        let tracker = makeTracker()
        tracker.noteProgress("4;3", of: id)

        tracker.trackProgress { _ in false }
        XCTAssertEqual(tracker.progress(of: id), "4;3", "only a fall from busy is an exit")

        tracker.trackProgress { _ in true }
        tracker.trackProgress { _ in false }

        XCTAssertEqual(tracker.progress(of: id), AgentRules.clearedProgress)
        XCTAssertFalse(tracker.reportsProgress(id), "the next Claude's idle prompt would be taken as already caught")
        XCTAssertEqual(tracker.outcome(of: id, agentName: "claude").state, .idle)
    }

    func test_aFinishedCommand_endsItsProgress_andTheNextProgramIsWatchedAfresh() {
        let tracker = makeTracker()
        tracker.noteProgress("4;3", of: id)
        tracker.trackProgress { _ in true }

        tracker.endProgress(of: id)
        XCTAssertEqual(tracker.progress(of: id), AgentRules.clearedProgress)
        XCTAssertFalse(tracker.reportsProgress(id))

        tracker.noteProgress("4;3", of: id)
        tracker.trackProgress { _ in false }
        XCTAssertEqual(tracker.progress(of: id), "4;3", "the last program's busy reading ended this one's progress")
    }

    func test_anAgentThatLeftACommandRunning_stillReportsWork_thoughItReadsIdle() {
        let tracker = makeTracker()
        tracker.noteStatus(
            TerminalProgramStatus(state: .working, app: "claude-code", message: "1 shell still running"), of: id)
        XCTAssertEqual(tracker.outcome(of: id, agentName: "claude").state, .idle)
        XCTAssertEqual(tracker.reportingWork, [id])
        tracker.noteStatus(TerminalProgramStatus(state: .done, app: "claude-code"), of: id)
        XCTAssertEqual(tracker.reportingWork, [])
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
