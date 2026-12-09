import Testing
import ZenTermTestSupport

@testable import ServerKit

@Suite(.leakChecked)
struct StreamClosedCourseTests {
    @Test func aTerminalOnAnOfflineMachine_waitsForItsLine_insteadOfEndingThePane() {
        let offline = ServerError.refused(kind: "unavailable", message: "air is not connected", removed: false)

        #expect(ServerConnection.course(afterStreamClosed: .failure(offline)) == .reattach)
    }

    @Test func aLiveTerminal_reattaches_andAnEndedOne_endsThePane() {
        #expect(ServerConnection.course(afterStreamClosed: .success(true)) == .reattach)
        #expect(ServerConnection.course(afterStreamClosed: .success(false)) == .end)
    }

    @Test func aLostLinkToThisMacsServer_leavesThePaneToTheReconnect() {
        #expect(ServerConnection.course(afterStreamClosed: .failure(ServerError.disconnected)) == .leave)
        #expect(ServerConnection.course(afterStreamClosed: .failure(ServerError.closed)) == .leave)
    }

    @Test func anyOtherRefusal_endsThePane() {
        let gone = ServerError.refused(kind: "not_found", message: "", removed: true)

        #expect(ServerConnection.course(afterStreamClosed: .failure(gone)) == .end)
    }
}
