import ServerKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

@Suite(.leakChecked)
struct OutliveParentUnsupportedTests {
    @Test func aServerThatDoesNotKnowTheCallIsUnsupported_andAnyOtherRefusalIsNot() {
        let unknown = ServerError.refused(kind: "unknown_method", message: "no such method")
        #expect(OutliveParentUnsupported(unknown, at: "t7") == OutliveParentUnsupported(machine: nil))

        let older = ServerError.refused(kind: "needs_update", message: "air needs an update")
        #expect(OutliveParentUnsupported(older, at: "air/t7") == OutliveParentUnsupported(machine: "air"))

        #expect(OutliveParentUnsupported(ServerError.refused(kind: "not_found", message: "gone"), at: "t7") == nil)
        #expect(OutliveParentUnsupported(ServerError.disconnected, at: "t7") == nil)
    }
}
