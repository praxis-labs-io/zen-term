import Foundation
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

@MainActor
@Suite(.leakChecked, .serialized, ServedSurfaceSuite.prerequisites, .testServer)
final class ServerOutliveParentTests: ServedSurfaceSuite {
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

    @Test func aChildToldToEndWithItsParentAgainDoes_andLosesTheLabel() async throws {
        let server = terminalServer()
        let parent = try await connection.run(
            TerminalRunRequest(argv: ["/bin/cat"], labels: ["owner": "zen-1451-tests"]))
        let docked = try await child(of: parent)
        server.reattach(
            mountedSurface(delegate: nil), to: docked.address, TerminalSurfaceConfig(command: "/bin/cat"), labels: [:])
        func label() async -> String?? {
            (try? await connection.terminal(docked.address)).map { $0.labels[ServerLabel.outlivesParent] }
        }
        try await server.outliveParent(docked.address)
        #expect(try await connection.terminal(docked.address).endsWithParent == false)
        await waitUntil("the label to be set", timeout: Self.serverTimeout) { await label() == .some("true") }

        try await server.endWithParent(docked.address)

        #expect(try await connection.terminal(docked.address).endsWithParent == true)
        await waitUntil("the label to go", timeout: Self.serverTimeout) { await label() == .some(nil) }
        _ = try await connection.kill(parent.address, caller: nil, byUser: false)
        await waitUntil("the child to end with its parent", timeout: Self.serverTimeout) {
            try await !self.connection.terminal(docked.address).isLive
        }
    }
}
