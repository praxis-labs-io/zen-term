import ControlProtocol
import TabKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct ControlPaneMoveRefusalTests {
    private func refusal(_ args: ControlArgs) -> ControlErrorCode? {
        var reply: ControlReply?
        ControlResponder(windows: { [] }, keyWindow: { nil }).respond(
            to: ControlRequest(id: 1, cmd: .paneMove, args: args)
        ) { reply = $0 }
        guard case .failure(let error)? = reply else { return nil }
        return error.code
    }

    @Test func aMoveNeedsExactlyOneWay_andAWorkspaceOnlyWithANewTab() {
        #expect(refusal(ControlArgs(pane: 5, newTab: true, toward: .left)) == .badRequest)
        #expect(refusal(ControlArgs(tab: "w1.t2", pane: 5, toward: .left)) == .badRequest)
        #expect(refusal(ControlArgs(tab: "w1.t2", pane: 5, newTab: true)) == .badRequest)
        #expect(refusal(ControlArgs(workspace: "api", tab: "w1.t2", pane: 5)) == .badRequest)
        #expect(refusal(ControlArgs(workspace: "api", pane: 5, toward: .left)) == .badRequest)
        #expect(refusal(ControlArgs(pane: 5, newTab: false)) == .badRequest)
        #expect(refusal(ControlArgs(pane: 5, edge: .bottom, toward: .left)) == .badRequest)
        #expect(refusal(ControlArgs(pane: 5, newTab: true, edge: .bottom)) == .badRequest)
        #expect(refusal(ControlArgs(pane: 5, toward: .left, scratch: true)) == .badRequest)
        #expect(refusal(ControlArgs(pane: 5, newTab: true, scratch: true)) == .badRequest)
        #expect(refusal(ControlArgs(pane: 5, edge: .bottom, scratch: true)) == .badRequest)
        #expect(refusal(ControlArgs(pane: 5, float: true, scratch: true)) == .badRequest)
        #expect(refusal(ControlArgs(tab: "w1.t2", pane: 5, float: true)) == .badRequest)
        #expect(refusal(ControlArgs(pane: 5, float: true)) == .notFound)
        #expect(refusal(ControlArgs(pane: 5, scratch: true)) == .notFound)
        #expect(refusal(ControlArgs(tab: "w1.t2", pane: 5, scratch: true)) == .notFound)
        #expect(refusal(ControlArgs(pane: 5, edge: .bottom)) == .notFound)
        #expect(refusal(ControlArgs(tab: "w1.t2", pane: 5, edge: .right)) == .notFound)
        #expect(refusal(ControlArgs(tab: "w1.t2", pane: 5)) == .notFound)
        #expect(refusal(ControlArgs(pane: 5, newTab: true)) == .notFound)
        #expect(refusal(ControlArgs(workspace: "api", pane: 5, newTab: true)) == .notFound)
    }

    @Test func eachRefusalHasItsCode() {
        let refusals: [PaneMove.Refusal] = [
            .float, .sameTab, .sameDrawer, .sameScratch, .onlyPane, .otherMachine("air"),
            .offline("air"),
            .focusMode, .noRoom,
            .notStarted, .gone,
        ]
        let codes = refusals.map { ControlResponder.error($0, moving: 5).code }
        #expect(
            codes == [
                .badRequest, .refused, .refused, .refused, .refused, .refused, .refused, .refused, .failed,
                .failed,
                .notFound,
            ])
    }

    @Test func eachFloatRefusalHasItsCode() {
        let refusals: [PaneMove.Refusal] = [
            .page, .noParent, .parentClosed, .parentAgentEnded, .otherWindow, .serverNeedsUpdate(machine: nil),
            .serverFailed("no"), .serverUnconfirmed, .endsWithParentNow(after: .parentClosed),
        ]
        #expect(
            refusals.map { ControlResponder.error($0, moving: 5).code } == [
                .badRequest, .refused, .refused, .refused, .refused, .refused, .failed, .failed, .refused,
            ])
    }

    @Test func aMachineRefusalNamesTheMachine() {
        #expect(PaneMove.Refusal.otherMachine("air").message.contains("air"))
        #expect(PaneMove.Refusal.otherMachine(nil).message.contains("this Mac"))
    }

    @Test func aPlaceInALayoutIsOneWay_andBesideNeedsItsSide() {
        #expect(refusal(ControlArgs(pane: 5, beside: 6)) == .badRequest)
        #expect(refusal(ControlArgs(pane: 5, side: .left)) == .badRequest)
        #expect(refusal(ControlArgs(pane: 5, between: [6])) == .badRequest)
        #expect(refusal(ControlArgs(pane: 5, toward: .up, beside: 6, side: .left)) == .badRequest)
        #expect(refusal(ControlArgs(tab: "w1.t2", pane: 5, between: [6, 7])) == .badRequest)
        #expect(refusal(ControlArgs(pane: 5, scratch: true, layoutEdge: .left)) == .badRequest)
        #expect(refusal(ControlArgs(pane: 5, beside: 6, side: .left)) == .notFound)
        #expect(refusal(ControlArgs(pane: 5, between: [6, 7])) == .notFound)
        #expect(refusal(ControlArgs(pane: 5, toward: .up, swap: 6)) == .badRequest)
        #expect(refusal(ControlArgs(tab: "w1.t2", pane: 5, swap: 6)) == .badRequest)
        #expect(refusal(ControlArgs(pane: 5, swap: 6)) == .notFound)
        #expect(refusal(ControlArgs(tab: "w1.t2", pane: 5, layoutEdge: .left)) == .notFound)
    }

    @Test func eachPlacingRefusalHasItsCode() {
        let codes = [PaneRearrangeRefusal.focusMode, .nothingToChange, .tooSmall, .drawer, .float].map {
            ControlResponder.error($0, placing: 5).code
        }
        #expect(codes == [.refused, .refused, .failed, .badRequest, .badRequest])
        #expect(ControlResponder.error(.nothingToChange, placing: 5).message == "Pane 5 is already in that place.")
    }

    @Test func aTargetInAnotherWindowIsRefused_andSameWindowDestinationsResolve() throws {
        if case .failure(let error) = ControlResponder.paneDestination(
            tab: (TabID(2), false), workspace: nil, edge: nil, scratch: false)
        {
            #expect(error.code == .refused)
            #expect(error.message == "A pane cannot move to another window.")
        } else {
            Issue.record("expected cross-window tab refusal")
        }
        if case .failure(let error) = ControlResponder.paneDestination(
            tab: nil, workspace: (WorkspaceID(raw: 2), false), edge: nil, scratch: false)
        {
            #expect(error.code == .refused)
            #expect(error.message == "A pane cannot move to another window.")
        } else {
            Issue.record("expected cross-window workspace refusal")
        }
        #expect(
            try ControlResponder.paneDestination(
                tab: (TabID(2), true), workspace: nil, edge: .bottom, scratch: false
            ).get() == .drawer(.bottom, of: TabID(2)))
        #expect(
            try ControlResponder.paneDestination(
                tab: (TabID(2), true), workspace: nil, edge: nil, scratch: true
            ).get() == .scratch(of: TabID(2)))
        #expect(
            try ControlResponder.paneDestination(
                tab: nil, workspace: (WorkspaceID(raw: 2), true), edge: nil, scratch: false
            ).get() == .newTab(in: WorkspaceID(raw: 2)))
    }
}
