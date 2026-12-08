import ServerTestSupport
import XCTest
import ZenTermTestSupport

@testable import ServerKit

// A test's server stops for good: one left running is detached through launchd and outlives the test run.
final class ServerTeardownTests: ServedSurfaceTestCase {

    func test_endingTheServer_leavesNoServerProcessAndNoRoot() async throws {
        _ = try await served("exec sleep 300")
        XCTAssertFalse(root.serverProcesses().isEmpty, "the test's server never started")

        let server = try XCTUnwrap(self.server)

        await endServer()

        await waitUntil("the test's server to exit", timeout: .seconds(15)) { self.root.serverProcesses().isEmpty }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.url.path), "the test's root outlived it")
        await assertClosed(connection, "the test's connection")
        do {
            _ = try await server.liveTerminals()
            XCTFail("the test's TerminalServer can still start the server")
        } catch {}
    }

    func test_stopServer_leavesNoServerProcess_andNeverStartsItAgain() async throws {
        _ = try await connection.terminals()
        XCTAssertFalse(root.serverProcesses().isEmpty, "the test's server never started")

        try await connection.stopServer(within: 10)

        await waitUntil("the server to exit", timeout: .seconds(15)) { self.root.serverProcesses().isEmpty }
        await assertClosed(connection, "the stopping connection")
    }

    func test_stopServer_givesUpAtItsDeadline_countedFromTheCall() async throws {
        let running = root.serverProcesses()
        XCTAssertFalse(running.isEmpty, "the test's server never started")
        connection.close()
        let fresh = ServerConnection(endpoint: endpoint)
        do {
            try await fresh.stopServer(within: 0.001)
            XCTFail("a stop finished inside a deadline too short to connect")
        } catch ServerError.stopFailed {}

        await assertClosed(fresh, "the connection whose stop gave up")
        XCTAssertEqual(root.serverProcesses(), running, "a stop past its deadline still stopped the server")
    }

    // A closed connection starts nothing again, so the server it stopped stays stopped.
    private func assertClosed(
        _ connection: ServerConnection, _ what: String, file: StaticString = #filePath, line: UInt = #line
    ) async {
        do {
            try await connection.connect()
            XCTFail("\(what) can still connect", file: file, line: line)
        } catch ServerError.closed {
        } catch {
            XCTFail("\(what) failed to connect for another reason: \(error)", file: file, line: line)
        }
    }
}
