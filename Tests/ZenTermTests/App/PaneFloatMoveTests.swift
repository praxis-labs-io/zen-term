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
        9: .init(parent: 7)
    ]
    private var parents: [Int: PaneFloatMove.Parent] = [
        7: .init(tab: TabID(2))
    ]
    private var asked: [String] = []
    private var moved: [TabID] = []
    private var endsAgain = 0

    private var floatMove: PaneFloatMove { PaneFloatMove(pane: { self.panes[$0] }, parent: { self.parents[$0] }) }

    private func run(at address: String? = "t9", during call: () throws -> Void = {}) async -> Result<
        TabID, PaneMove.Refusal
    > {
        await floatMove.run(
            9, at: address,
            endWithParent: {
                try call()
                self.asked.append($0)
            },
            endsAgain: { self.endsAgain += 1 },
            move: {
                self.floatMove.target(of: 9).map {
                    self.moved.append($0)
                    return $0
                }
            })
    }

    @Test func aPaneGoesToTheTabThatHoldsItsParent_onceItsServerEndsItWithThatParent() async {
        #expect(await run() == .success(TabID(2)))
        #expect(asked == ["t9"])
        #expect(moved == [TabID(2)])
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
        #expect(endsAgain == 0)
    }

    @Test func aParentThatClosesWhileTheServerAnswersStopsTheMove_andThePaneIsRecordedAsEndingWithIt() async {
        #expect(await run(during: { self.parents[7] = nil }) == .failure(.parentClosed))
        #expect(moved.isEmpty)
        #expect(endsAgain == 1)
    }

    @Test func aSecondRequestThatFindsThePaneMovedSucceeds_andMovesNothing() async {
        #expect(await run(during: { self.panes[9]?.isFloat = true }) == .success(TabID(2)))
        #expect(moved.isEmpty)
    }

    @Test func aParentThatChangesTabWhileTheServerAnswersIsFollowed() async {
        #expect(await run(during: { self.parents[7]?.tab = TabID(3) }) == .success(TabID(3)))
        #expect(moved == [TabID(3)])
    }
}
