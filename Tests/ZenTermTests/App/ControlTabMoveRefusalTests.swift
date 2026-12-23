import ControlProtocol
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct ControlTabMoveRefusalTests {
    private func refusal(_ args: ControlArgs) -> ControlErrorCode? {
        var reply: ControlReply?
        ControlResponder(windows: { [] }, keyWindow: { nil }).respond(
            to: ControlRequest(id: 1, cmd: .tabMove, args: args)
        ) { reply = $0 }
        guard case .failure(let error)? = reply else { return nil }
        return error.code
    }

    @Test func aMoveNeedsExactlyOneOfAStepThatIsNotZeroAndAWorkspace() {
        #expect(refusal(ControlArgs(tab: "w1.t1")) == .badRequest)
        #expect(refusal(ControlArgs(tab: "w1.t1", step: 0)) == .badRequest)
        #expect(refusal(ControlArgs(workspace: "alpha", tab: "w1.t1", step: 1)) == .badRequest)
        #expect(refusal(ControlArgs(tab: "w1.t1", step: 1)) == .notFound)
    }

    @Test func aTabMoveRefusesAnotherWindow_sameWorkspace_andAnotherMachine() {
        let otherWindow = ControlResponder.tabMoveRefusal(
            sameWindow: false, sameWorkspace: false, sourceMachine: nil, targetName: "web", targetMachine: nil)
        #expect(otherWindow?.code == .refused)
        #expect(otherWindow?.message == "A tab cannot move to another window.")

        let sameWorkspace = ControlResponder.tabMoveRefusal(
            sameWindow: true, sameWorkspace: true, sourceMachine: nil, targetName: "api", targetMachine: nil)
        #expect(sameWorkspace?.code == .refused)
        #expect(sameWorkspace?.message == "That tab is already in api.")

        let otherMachine = ControlResponder.tabMoveRefusal(
            sameWindow: true, sameWorkspace: false, sourceMachine: nil, targetName: "remote", targetMachine: "air")
        #expect(otherMachine?.code == .refused)
        #expect(otherMachine?.message.contains("air") == true)

        let allowed = ControlResponder.tabMoveRefusal(
            sameWindow: true, sameWorkspace: false, sourceMachine: "air", targetName: "remote", targetMachine: "air")
        #expect(allowed == nil)
    }
}
