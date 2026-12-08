import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct SurfaceFailureActionsTests {
    @Test func aSurfaceThatFailedToStartOffersCloseAndRetry_eachRunningItsOwnAction() {
        var ran: [String] = []
        let actions = WindowController.surfaceFailureActions(
            close: { ran.append("close") }, retry: { ran.append("retry") })

        #expect(actions.map(\.title) == ["Close Pane", "Retry"])
        #expect(actions.map(\.kind) == [.destructive, .primary])
        for action in actions { action.run() }
        #expect(ran == ["close", "retry"])
    }
}
