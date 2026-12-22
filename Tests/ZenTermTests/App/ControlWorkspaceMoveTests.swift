import ControlProtocol
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct ControlWorkspaceMoveTests {
    private func refusal(_ args: ControlArgs) -> ControlErrorCode? {
        var reply: ControlReply?
        ControlResponder(windows: { [] }, keyWindow: { nil }).respond(
            to: ControlRequest(id: 1, cmd: .workspaceMove, args: args)
        ) { reply = $0 }
        guard case .failure(let error)? = reply else { return nil }
        return error.code
    }

    @Test func aMoveNeedsAStepThatIsNotZero_andAnOpenWorkspace() {
        #expect(refusal(ControlArgs(workspace: "alpha")) == .badRequest)
        #expect(refusal(ControlArgs(workspace: "alpha", step: 0)) == .badRequest)
        #expect(refusal(ControlArgs(workspace: "alpha", step: 1)) == .notFound)
    }
}
