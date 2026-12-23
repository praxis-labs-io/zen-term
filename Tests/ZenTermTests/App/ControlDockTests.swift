import ControlProtocol
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct ControlDockTests {
    @Test func dockingAPaneThatIsNotOpenIsNotFound() {
        var reply: ControlReply?
        ControlResponder(windows: { [] }, keyWindow: { nil }).respond(
            to: ControlRequest(id: 1, cmd: .paneDock, args: ControlArgs(pane: .token(3)))
        ) { reply = $0 }
        guard case .failure(let error)? = reply else {
            Issue.record("pane.dock answered \(String(describing: reply))")
            return
        }
        #expect(error.code == .notFound)
    }

    @Test func eachRefusalHasItsCode_andAnOldServerSaysToUpdate() {
        let code = { (refusal: FloatDock.Refusal) in ControlResponder.error(refusal, docking: 3).code }
        #expect(code(.notAgentFloat) == .badRequest)
        #expect(code(.closed) == .notFound)
        #expect(code(.otherMachine("air")) == .refused)
        #expect(code(.noRoom) == .refused)
        #expect(code(.focusMode) == .refused)
        #expect(code(.serverNeedsUpdate(machine: nil)) == .refused)
        #expect(code(.notStarted) == .failed)
        #expect(code(.serverFailed("down")) == .failed)
        #expect(code(.serverUnconfirmed) == .failed)
        #expect(code(.outlivesParentNow(after: .focusMode)) == .refused)

        let remote = ControlResponder.error(.serverNeedsUpdate(machine: "air"), docking: 3).message
        #expect(remote == "ZenTerm Server on air is older than this app. Update it, then dock the float.")
        let other = ControlResponder.error(.otherMachine("air"), docking: 3).message
        #expect(other.contains("runs on air"))
    }
}
