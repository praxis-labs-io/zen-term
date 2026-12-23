import ControlProtocol
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct ControlPaneMoveRefusalTests {
    private static let close = CloseStakes(closesWindow: false, isRunning: true, panes: [], floats: ["Scratch"])
        .refusal(closing: "that tab")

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
            .float, .sameTab, .sameDrawer, .sameScratch, .onlyPane, .onlyPaneInLayout, .otherMachine("air"),
            .offline("air"),
            .focusMode, .noRoom,
            .notStarted, .gone,
            .endsWork(Self.close),
        ]
        let codes = refusals.map { ControlResponder.error($0, moving: 5).code }
        #expect(
            codes == [
                .badRequest, .refused, .refused, .refused, .refused, .refused, .refused, .refused, .refused, .failed,
                .failed,
                .notFound, .refused,
            ])
    }

    @Test func aMoveThatEmptiesATabWithWorkRunningNamesWhatWouldEnd() {
        let error = ControlResponder.error(.endsWork(Self.close), moving: 5)

        #expect(
            error.message
                == "Pane 5 did not move. It is the last pane in its tab. Closing that tab would stop Scratch.")
        #expect(error.details?.floats == ["Scratch"])
        guard case .message(let asked) = PaneMove.Refusal.confirm(ending: Self.close).body else {
            Issue.record("the confirm has no message")
            return
        }
        #expect(asked == "Moving this pane will close its tab and stop Scratch.")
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
        #expect(refusal(ControlArgs(tab: "w1.t2", pane: 5, layoutEdge: .left)) == .notFound)
    }

    @Test func eachPlacingRefusalHasItsCode() {
        let codes = [PaneRearrangeRefusal.focusMode, .nothingToChange, .tooSmall, .drawer, .float].map {
            ControlResponder.error($0, placing: 5).code
        }
        #expect(codes == [.refused, .refused, .failed, .badRequest, .badRequest])
    }
}
