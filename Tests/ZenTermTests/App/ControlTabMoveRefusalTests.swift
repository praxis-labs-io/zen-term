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
}
