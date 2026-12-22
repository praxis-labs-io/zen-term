import Foundation
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit

@MainActor
@Suite(.leakChecked, .serialized, ServerSuite.serverBuilt, .testServer)
final class ServerOutliveParentTests: ServerSuite {
    private func child(of parent: ServerTerminal) async throws -> ServerTerminal {
        var request = TerminalRunRequest(argv: ["/bin/cat"], labels: ["owner": "zen-1434-tests"])
        request.setParent(parent.address)
        return try await connection.run(request)
    }

    @Test func aChildToldToOutliveItsParentKeepsRunning_whenItsParentEnds() async throws {
        let parent = try await connection.run(
            TerminalRunRequest(argv: ["/bin/cat"], labels: ["owner": "zen-1434-tests"]))
        let docked = try await child(of: parent)
        let float = try await child(of: parent)

        #expect(try await connection.outliveParent(docked.address).address == docked.address)
        _ = try await connection.kill(parent.address, caller: nil, byUser: false)

        await waitUntil("the child that still ends with its parent to end", timeout: Self.serverTimeout) {
            try await !self.connection.terminal(float.address).isLive
        }
        #expect(try await connection.terminal(docked.address).isLive)
        _ = try await connection.kill(docked.address, caller: nil, byUser: false)
    }
}
