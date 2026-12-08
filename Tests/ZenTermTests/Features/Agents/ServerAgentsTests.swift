import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct ServerAgentsTests {
    private func record(_ state: TerminalProgramStatus.State?, turn: UInt64 = 0) -> TerminalStatusRecord {
        TerminalStatusRecord(status: state.map { TerminalProgramStatus(state: $0) }, turn: turn)
    }

    @Test func anAgentWaitsWhenTheSidebarWouldReadItBlocked_soAFailedOneWaitsAndAFinishedTurnDoesNot() {
        let agents = ServerAgents()
        agents.update([
            "t1": record(.blocked(.permission)), "t2": record(.failed), "t3": record(.done, turn: 2),
            "t4": record(.working), "t5": record(.idle), "t6": record(nil, turn: 1), "t7": record(.blocked(nil)),
        ])

        #expect(agents.waiting == ["t1", "t2", "t7"])
        #expect(agents.records["t3"]?.turn == 2)
    }

    @Test func aChangeIsReportedOnce_andAnUnchangedUpdateReportsNothing() {
        let agents = ServerAgents()
        var changes = 0
        agents.onChange = { changes += 1 }

        agents.update(["t1": record(.working)])
        agents.update(["t1": record(.working)])
        agents.update(["t1": record(.blocked(nil))])
        agents.update([:])

        #expect(changes == 3)
        #expect(agents.waiting.isEmpty)
    }
}
