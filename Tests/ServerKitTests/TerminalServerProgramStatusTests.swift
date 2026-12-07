import Foundation
import ServerKit
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import TerminalKit

@MainActor
@Suite(.enabled(if: FileManager.default.isExecutableFile(atPath: TestServerRoot.executable.path)))
struct TerminalServerProgramStatusTests {
    @Test func aTerminalNoSurfaceShowsReportsItsStatusAndFinishedTurns() async throws {
        let root = try TestServerRoot()
        defer { root.end() }
        let connection = ServerConnection(endpoint: root.endpoint)
        defer { connection.close() }
        let server = root.terminalServer()
        var changes = 0
        server.onProgramStatusesChanged = { changes += 1 }
        _ = try await server.liveTerminals()
        try await connection.connect()
        let script = #"""
            r(){ printf '\033]7501;%s\033\\' "$1"; }
            r state=working; r state=done; r state=blocked:kind=question:app=claude-code; read -r _
            """#
        let agent = try await connection.run(
            TerminalRunRequest(argv: ["/bin/sh", "-c", script], cwd: root.scratch.path))

        await waitUntil("the blocked report", timeout: .seconds(15)) {
            server.programStatuses[agent.address]?.status?.state == .blocked(.question)
        }
        #expect(server.programStatuses[agent.address]?.turn == 1)
        #expect(server.programStatuses[agent.address]?.status?.app == "claude-code")
        #expect(changes > 0)

        server.end(agent.address)
        await waitUntil("the ended terminal's status to clear", timeout: .seconds(15)) {
            server.programStatuses[agent.address] == nil
        }
    }

    @Test func anAddedMachinesTerminalIsNotAnAgentHere() throws {
        let root = try TestServerRoot()
        defer { root.end() }
        let server = root.terminalServer()
        let blocked = ServerProgramStatus(report: .init(state: "blocked"), turn: 0)

        server.statusChanged("laptop/t3", blocked)
        server.statusChanged("t3", blocked)

        #expect(Array(server.programStatuses.keys) == ["t3"])
    }
}
