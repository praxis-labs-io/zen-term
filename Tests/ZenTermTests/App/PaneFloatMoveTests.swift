import TabKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
final class PaneFloatMoveTests {
    private struct ServerDown: Error {}

    private var panes: [Int: PaneFloatMove.Pane] = [
        9: .init(parent: 7, outlivesParent: true)
    ]
    private var parents: [Int: PaneFloatMove.Parent] = [
        7: .init(tab: TabID(2))
    ]
    private var asked: [String] = []
    private var restored: [String] = []
    private var moved: [TabID] = []
    private var records: [Bool] = []

    private var floatMove: PaneFloatMove { PaneFloatMove(pane: { self.panes[$0] }, parent: { self.parents[$0] }) }

    private func run(
        at address: String? = "t9", refusingToMove refusal: PaneMove.Refusal? = nil,
        restoring: () throws -> Void = {}, during call: () throws -> Void = {}
    ) async -> Result<TabID, PaneMove.Refusal> {
        await withoutActuallyEscaping(call) { call in
            await withoutActuallyEscaping(restoring) { restoring in
                await floatMove.run(
                    9, at: address,
                    on: PaneFloatMove.Server(
                        endWithParent: {
                            try call()
                            self.asked.append($0)
                        },
                        outliveParent: {
                            try restoring()
                            self.restored.append($0)
                        }),
                    recordOutlives: {
                        self.records.append($0)
                        self.panes[9]?.outlivesParent = $0
                    },
                    move: {
                        self.moved.append($0)
                        return refusal.map { .failure($0) } ?? .success($0)
                    })
            }
        }
    }

    @Test func aPaneGoesToTheTabThatHoldsItsParent_onceItsServerEndsItWithThatParent() async {
        #expect(await run() == .success(TabID(2)))
        #expect(asked == ["t9"])
        #expect(moved == [TabID(2)])
        #expect(records == [false])
        #expect(restored.isEmpty)
    }

    @Test func aPaneWithNoParentPresentIsRefused_andTheReasonSaysWhichIsGone() {
        parents[7]?.hasAgent = false
        #expect(floatMove.target(of: 9) == .failure(.parentAgentEnded))
        parents[7] = nil
        #expect(floatMove.target(of: 9) == .failure(.parentClosed))
        panes[9]?.parent = nil
        #expect(floatMove.target(of: 9) == .failure(.noParent))
        panes[9] = nil
        #expect(floatMove.target(of: 9) == .failure(.gone))
    }

    @Test func aParentInAnotherWindowOrOnAnotherMachineIsRefused() {
        parents[7]?.isInThisWindow = false
        #expect(floatMove.target(of: 9) == .failure(.otherWindow))
        parents[7]?.isInThisWindow = true
        parents[7]?.machine = "air"
        #expect(floatMove.target(of: 9) == .failure(.otherMachine("air")))
        panes[9]?.machine = "air"
        #expect(floatMove.target(of: 9) == .success(TabID(2)))
        panes[9]?.offlineMachine = "air"
        #expect(floatMove.target(of: 9) == .failure(.offline("air")))
    }

    @Test func aFloatAndAPageAreRefused() {
        panes[9]?.isFloat = true
        #expect(floatMove.target(of: 9) == .failure(.float))
        panes[9]?.isFloat = false
        panes[9]?.isPage = true
        #expect(floatMove.target(of: 9) == .failure(.page))
    }

    @Test func aRefusedPaneStaysWhereItIs_andItsServerIsNotAsked() async {
        parents[7] = nil
        #expect(await run() == .failure(.parentClosed))
        parents[7] = .init(tab: TabID(2))
        #expect(await run(at: nil) == .failure(.notStarted))
        #expect(asked.isEmpty)
        #expect(moved.isEmpty)
    }

    @Test func aPaneItsServerRefusedStaysWhereItIs_andAnOlderServerNeedsAnUpdate() async {
        let old = await run(during: { throw ParentCallUnsupported(machine: "air") })
        #expect(old == .failure(.serverNeedsUpdate(machine: "air")))
        let down = await run(during: { throw ServerDown() })
        guard case .failure(.serverFailed) = down else {
            Issue.record("a server that did not answer gave \(down)")
            return
        }
        #expect(moved.isEmpty)
        #expect(records.isEmpty)
        #expect(await run(during: { throw ParentCallUnconfirmed() }) == .failure(.serverUnconfirmed))
        #expect(PaneMove.Refusal.serverUnconfirmed.message.contains("may already end with its parent"))
    }

    @Test func aParentThatClosesWhileTheServerAnswersStopsTheMove_andThePaneOutlivesItAgain() async {
        #expect(await run(during: { self.parents[7] = nil }) == .failure(.parentClosed))
        #expect(moved.isEmpty)
        #expect(restored == ["t9"])
        #expect(panes[9]?.outlivesParent == true)
    }

    @Test func aParentThatChangesTabWhileTheServerAnswersIsFollowed() async {
        #expect(await run(during: { self.parents[7]?.tab = TabID(3) }) == .success(TabID(3)))
        #expect(moved == [TabID(3)])
    }

    @Test func aMoveRefusedAfterTheServerAnswersSetsThePaneBack() async {
        #expect(await run(refusingToMove: .offline("air")) == .failure(.offline("air")))
        #expect(restored == ["t9"])
        #expect(panes[9]?.outlivesParent == true)
    }

    @Test func aPaneThatCannotBeSetBackIsRecordedAsEndingWithItsParent_andTheRefusalSaysSo() async {
        let refused = await run(restoring: { throw ServerDown() }, during: { self.parents[7]?.hasAgent = false })
        #expect(refused == .failure(.endsWithParentNow(after: .parentAgentEnded)))
        #expect(panes[9]?.outlivesParent == false)
        let message = PaneMove.Refusal.endsWithParentNow(after: .parentAgentEnded).message
        #expect(message.hasSuffix("The pane now ends with its parent."))
        #expect(message.hasPrefix(PaneMove.Refusal.parentAgentEnded.message))
    }

    @Test func aSetBackWhoseAnswerWasLostKeepsThePaneFromClosingWithItsParent() async {
        let refused = await run(restoring: { throw ParentCallUnconfirmed() }, during: { self.parents[7] = nil })
        #expect(refused == .failure(.serverUnconfirmed))
        #expect(panes[9]?.outlivesParent == true)
    }

    @Test func aPaneThatNeverOutlivedItsParentIsNotMadeToByALateRefusal() async {
        panes[9]?.outlivesParent = false
        #expect(await run(during: { self.parents[7] = nil }) == .failure(.parentClosed))
        #expect(restored.isEmpty)
        #expect(panes[9]?.outlivesParent == false)
    }

    @Test func aPaneThatClosesWhileTheServerAnswersIsOnlyGone() async {
        #expect(await run(restoring: { throw ServerDown() }, during: { self.panes[9] = nil }) == .failure(.gone))
        #expect(moved.isEmpty)
    }

    @Test func aPaneAlreadyMovedWhileTheServerAnswersSucceeds_andMovesNothing() async {
        #expect(await run(during: { self.panes[9]?.isFloat = true }) == .success(TabID(2)))
        #expect(moved.isEmpty)
        #expect(restored.isEmpty)
    }
}
