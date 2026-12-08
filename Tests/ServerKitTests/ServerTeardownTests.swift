import Foundation
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit

// A test's server stops for good: one left running is detached through launchd and outlives the test run.
@MainActor
@Suite(.leakChecked, .serialized, ServedSurfaceSuite.prerequisites, .testServer)
final class ServerTeardownTests: ServedSurfaceSuite {
    @Test func endingTheServer_leavesNoServerProcessAndNoRoot() async throws {
        _ = try await served("exec sleep 300")
        #expect(!root.serverProcesses().isEmpty, "the test's server never started")

        let server = try #require(server)

        endServer()

        await waitUntil("the test's server to exit", timeout: .seconds(15)) { root.serverProcesses().isEmpty }
        #expect(!FileManager.default.fileExists(atPath: root.url.path), "the test's root outlived it")
        await expectClosed(connection, "the test's connection")
        await #expect(throws: (any Error).self, "the test's TerminalServer can still start the server") {
            _ = try await server.liveTerminals()
        }
    }

    @Test func stopServer_leavesNoServerProcess_andNeverStartsItAgain() async throws {
        _ = try await connection.terminals()
        #expect(!root.serverProcesses().isEmpty, "the test's server never started")

        try await connection.stopServer(within: 10)

        await waitUntil("the server to exit", timeout: .seconds(15)) { root.serverProcesses().isEmpty }
        await expectClosed(connection, "the stopping connection")
    }

    @Test func stopServer_givesUpAtItsDeadline_countedFromTheCall() async throws {
        let running = root.serverProcesses()
        #expect(!running.isEmpty, "the test's server never started")
        connection.close()
        let fresh = ServerConnection(endpoint: root.endpoint)
        do {
            try await fresh.stopServer(within: 0.001)
            Issue.record("a stop finished inside a deadline too short to connect")
        } catch ServerError.stopFailed {}

        await expectClosed(fresh, "the connection whose stop gave up")
        #expect(root.serverProcesses() == running, "a stop past its deadline still stopped the server")
    }

    // A closed connection starts nothing again, so the server it stopped stays stopped.
    private func expectClosed(
        _ connection: ServerConnection, _ what: String, sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        do {
            try await connection.connect()
            Issue.record("\(what) can still connect", sourceLocation: sourceLocation)
        } catch ServerError.closed {
        } catch {
            Issue.record("\(what) failed to connect for another reason: \(error)", sourceLocation: sourceLocation)
        }
    }
}
