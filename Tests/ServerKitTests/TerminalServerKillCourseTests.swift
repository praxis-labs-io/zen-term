import ServerKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

@Suite(.leakChecked)
@MainActor
struct TerminalServerKillCourseTests {
    @Test func aTerminalTheServerCannotReachIsNotTakenForEnded() {
        #expect(TerminalServer.killCourse(after: ServerError.refused(kind: "unavailable", message: "")) == .retry)
        #expect(TerminalServer.killCourse(after: ServerError.disconnected) == .retry)
    }

    @Test(arguments: ["not_found", "machine_unknown"])
    func aTerminalTheServerDoesNotHaveIsEnded(kind: String) {
        #expect(TerminalServer.killCourse(after: ServerError.refused(kind: kind, message: "")) == .ended)
    }

    @Test func aKillWithNoAnswerMayHaveLeftTheProgramRunning() {
        #expect(
            TerminalServer.killCourse(after: ServerError.timedOut(method: "terminal.kill", seconds: 1)) == .mayStillRun)
    }
}
