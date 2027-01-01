import Foundation
import ServerKit
import TabKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct UnseenTurnEndsTests {
    private final class Fixture {
        let store = AttentionStore(now: { Date(timeIntervalSince1970: 0) })
        let pane = SurfaceIDs.mint()
        var isSeen = false
        var written: [Bool] = []
        var seenElsewhere = 0
        private(set) lazy var turnEnds = UnseenTurnEnds(
            attention: store, isSeen: { [unowned self] _ in isSeen },
            label: { [unowned self] _, turnUnseen in written.append(turnUnseen) },
            seenElsewhere: { [unowned self] in
                seenElsewhere += 1
                store.markSeen($0)
            })

        init() {
            store.register(pane, tab: TabID(1))
            store.onChange = { [unowned self] in turnEnds.syncLabels() }
        }

        var isWaiting: Bool { store.agentWait(of: pane) == .turnEnd }

        func serverHolds(turnUnseen: Bool) {
            turnEnds.labelsChanged(pane, turnUnseen ? [ServerLabel.turnUnseen: "true"] : [ServerLabel.name: "lead"])
        }
    }

    @Test func aMarkAnotherClientTakesOff_answersTheTurnEnd() {
        let fixture = Fixture()
        fixture.store.endTurn(fixture.pane, seen: false)
        fixture.serverHolds(turnUnseen: true)
        #expect(fixture.isWaiting, "this app's own mark, heard back")

        fixture.serverHolds(turnUnseen: false)

        #expect(!fixture.isWaiting)
        #expect(fixture.store.state(tab: TabID(1)) == .idle)
        #expect(fixture.seenElsewhere == 1)
        #expect(fixture.written == [true, false], "a reattach writes the last label again, so it has to be the clear")
    }

    @Test func thisAppsOwnClearHeardLate_neverAnswersTheNextTurnEnd() {
        let fixture = Fixture()
        fixture.store.endTurn(fixture.pane, seen: false)
        fixture.serverHolds(turnUnseen: true)
        fixture.store.markSeen(fixture.pane)
        fixture.store.endTurn(fixture.pane, seen: false)

        fixture.serverHolds(turnUnseen: false)
        #expect(fixture.isWaiting, "the clear of the turn end before this one")
        fixture.serverHolds(turnUnseen: true)
        #expect(fixture.isWaiting)
        #expect(fixture.seenElsewhere == 0)

        fixture.serverHolds(turnUnseen: false)
        #expect(!fixture.isWaiting)
    }

    @Test func aMarkTakenOffBeforeTheReport_neverWaits() {
        let fixture = Fixture()
        fixture.turnEnds.labelsLoaded(fixture.pane, turnUnseen: true)

        fixture.serverHolds(turnUnseen: false)
        fixture.turnEnds.reported(fixture.pane, .done)

        #expect(!fixture.isWaiting)
        #expect(fixture.seenElsewhere == 0, "nothing was showing to take down")
    }

    @Test func aMarkRestoredAtRelaunch_isAnsweredFromElsewhereToo() {
        let fixture = Fixture()
        fixture.turnEnds.labelsLoaded(fixture.pane, turnUnseen: true)
        fixture.turnEnds.reported(fixture.pane, .done)
        #expect(fixture.isWaiting)

        fixture.serverHolds(turnUnseen: false)

        #expect(!fixture.isWaiting)
    }

    @Test func aReconnectThatResendsTheLabels_neitherClearsNorBringsBackATurnEnd() {
        let fixture = Fixture()
        fixture.serverHolds(turnUnseen: true)
        #expect(!fixture.isWaiting, "another Mac's mark on a pane with nothing to see")

        fixture.store.endTurn(fixture.pane, seen: false)
        fixture.serverHolds(turnUnseen: false)
        #expect(fixture.isWaiting, "a snapshot the server took before this app's mark landed")
        fixture.serverHolds(turnUnseen: true)
        fixture.serverHolds(turnUnseen: true)
        #expect(fixture.isWaiting)

        fixture.store.markSeen(fixture.pane)
        fixture.serverHolds(turnUnseen: true)
        #expect(!fixture.isWaiting)
        #expect(fixture.written == [true, false])
        #expect(fixture.seenElsewhere == 0)
    }

    @Test(arguments: [false, true])
    func anAskOnAMarkedPane_outlivesTheMark(restoredAtRelaunch: Bool) {
        let fixture = Fixture()
        if restoredAtRelaunch {
            fixture.turnEnds.labelsLoaded(fixture.pane, turnUnseen: true)
        } else {
            fixture.store.endTurn(fixture.pane, seen: false)
            fixture.serverHolds(turnUnseen: true)
        }
        fixture.store.ask(fixture.pane, seen: false)

        fixture.serverHolds(turnUnseen: false)

        #expect(fixture.store.agentWait(of: fixture.pane) == .ask)
        #expect(fixture.store.state(tab: TabID(1)) == .waiting)
        #expect(fixture.store.unseenAsks == [fixture.pane])
        #expect(fixture.seenElsewhere == 0)
    }

    @Test func aMarkedPane_waitsAgainOnceItsAgentReportsRest() {
        for state in [TerminalProgramStatus.State.idle, .done] {
            let fixture = Fixture()

            fixture.turnEnds.labelsLoaded(fixture.pane, turnUnseen: true)
            #expect(!fixture.isWaiting, "a label alone does not say the agent is still at rest")
            fixture.turnEnds.reported(fixture.pane, state)

            #expect(fixture.isWaiting)
            #expect(fixture.store.state(tab: TabID(1)) == .waiting)
            #expect(fixture.written.isEmpty, "the terminal already carries the label")
        }
    }

    @Test func aReportBeforeTheLabels_restoresTheSame() {
        let fixture = Fixture()

        fixture.turnEnds.reported(fixture.pane, .done)
        #expect(!fixture.isWaiting)
        fixture.turnEnds.labelsLoaded(fixture.pane, turnUnseen: true)

        #expect(fixture.isWaiting)
    }

    @Test func aTurnSeenBeforeQuit_staysIdle() {
        let fixture = Fixture()

        fixture.turnEnds.labelsLoaded(fixture.pane, turnUnseen: false)
        fixture.turnEnds.reported(fixture.pane, .done)

        #expect(!fixture.isWaiting)
        #expect(fixture.written.isEmpty)
    }

    @Test func anAgentThatMovedOn_dropsTheMarkAndItsLabel() {
        for state in [TerminalProgramStatus.State.working, .blocked(nil), .failed] {
            for labelsFirst in [true, false] {
                let fixture = Fixture()

                if labelsFirst { fixture.turnEnds.labelsLoaded(fixture.pane, turnUnseen: true) }
                fixture.turnEnds.reported(fixture.pane, state)
                fixture.turnEnds.reported(fixture.pane, .done)
                if !labelsFirst { fixture.turnEnds.labelsLoaded(fixture.pane, turnUnseen: true) }

                #expect(!fixture.isWaiting, "\(state), labels first: \(labelsFirst)")
                #expect(fixture.written == [false], "\(state), labels first: \(labelsFirst)")
            }
        }
    }

    @Test func aPaneInViewWhenItWouldWait_isSeenAndLosesItsLabel() {
        let fixture = Fixture()
        fixture.isSeen = true

        fixture.turnEnds.labelsLoaded(fixture.pane, turnUnseen: true)
        fixture.turnEnds.reported(fixture.pane, .done)

        #expect(!fixture.isWaiting)
        #expect(fixture.written == [false])
    }

    @Test func lookingBeforeTheReport_answersTheMark() {
        let fixture = Fixture()
        fixture.turnEnds.labelsLoaded(fixture.pane, turnUnseen: true)

        fixture.isSeen = true
        fixture.turnEnds.answerPanesInView()
        fixture.isSeen = false
        fixture.turnEnds.reported(fixture.pane, .done)

        #expect(!fixture.isWaiting)
        #expect(fixture.written == [false])
    }

    @Test func aPaneInViewAsItsLabelsLoad_isAnsweredEvenIfYouLeaveBeforeTheReport() {
        let fixture = Fixture()
        fixture.isSeen = true

        fixture.turnEnds.labelsLoaded(fixture.pane, turnUnseen: true)
        fixture.isSeen = false
        fixture.turnEnds.reported(fixture.pane, .done)

        #expect(!fixture.isWaiting)
        #expect(fixture.written == [false])
    }

    @Test func aPaneOutOfView_keepsItsMarkWhenOthersAreAnswered() {
        let fixture = Fixture()
        fixture.turnEnds.labelsLoaded(fixture.pane, turnUnseen: true)

        fixture.turnEnds.answerPanesInView()
        fixture.turnEnds.reported(fixture.pane, .done)

        #expect(fixture.isWaiting)
    }

    @Test func labelsDeliveredAgain_neverBringBackAnAnsweredTurnEnd() {
        let fixture = Fixture()
        fixture.turnEnds.labelsLoaded(fixture.pane, turnUnseen: true)
        fixture.turnEnds.reported(fixture.pane, .done)
        fixture.store.markSeen(fixture.pane)
        #expect(fixture.written == [false])

        fixture.turnEnds.labelsLoaded(fixture.pane, turnUnseen: true)
        fixture.turnEnds.reported(fixture.pane, .done)

        #expect(!fixture.isWaiting)
        #expect(fixture.written == [false])
    }

    @Test func aTurnEndIsLabeledWhileItWaits_andClearedByWhateverAnswersIt() {
        let answers: [(AttentionStore, SurfaceID) -> Void] = [
            { $0.markSeen($1) }, { $0.answerAgent($1) }, { $0.setWorking($1, true) }, { $0.endAgent($1) },
        ]
        for answer in answers {
            let fixture = Fixture()
            fixture.store.endTurn(fixture.pane, seen: false)
            #expect(fixture.written == [true])

            answer(fixture.store, fixture.pane)

            #expect(fixture.written == [true, false])
        }
    }

    @Test func anAskIsNeverLabeled() {
        let fixture = Fixture()

        fixture.store.ask(fixture.pane, seen: false)

        #expect(fixture.written.isEmpty)
    }

    @Test func releasingAPaneThatWaits_keepsItsLabel() {
        let fixture = Fixture()
        fixture.store.endTurn(fixture.pane, seen: false)

        fixture.turnEnds.forget(fixture.pane)
        fixture.store.release(fixture.pane)

        #expect(!fixture.isWaiting)
        #expect(fixture.written == [true])
    }

    @Test func anAgentExitBeforeAReport_dropsThePendingMarkAndClearsItsLabel() {
        let fixture = Fixture()
        fixture.turnEnds.labelsLoaded(fixture.pane, turnUnseen: true)

        fixture.turnEnds.agentEnded(fixture.pane)
        fixture.turnEnds.reported(fixture.pane, .idle)

        #expect(!fixture.isWaiting)
        #expect(fixture.written == [false])
    }
}
