import ServerKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

@Suite(.leakChecked)
struct ParentCallUnsupportedTests {
    @Test func aServerThatDoesNotKnowTheCallIsUnsupported_andAnyOtherRefusalIsNot() {
        let unknown = ServerError.refused(kind: "unknown_method", message: "no such method")
        #expect(ParentCallUnsupported(unknown, at: "t7") == ParentCallUnsupported(machine: nil))

        let older = ServerError.refused(kind: "needs_update", message: "air needs an update")
        #expect(ParentCallUnsupported(older, at: "air/t7") == ParentCallUnsupported(machine: "air"))

        #expect(ParentCallUnsupported(ServerError.refused(kind: "not_found", message: "gone"), at: "t7") == nil)
        #expect(ParentCallUnsupported(ServerError.disconnected, at: "t7") == nil)
    }
}
