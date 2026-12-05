import ServerTestSupport
import XCTest

@testable import ServerKit

// A test's server stops for good: one left running is detached through launchd and outlives the test run.
final class ServerTeardownTests: ServedSurfaceTestCase {

    func test_endingTheServer_leavesNoServerProcessAndNoRoot() async throws {
        _ = try await served("exec sleep 300")
        XCTAssertFalse(root.serverProcesses().isEmpty, "the test's server never started")

        await endServer()
        try await Task.sleep(nanoseconds: TestServerRoot.restartWindow)

        XCTAssertEqual(root.serverProcesses(), [], "a server outlived the test's teardown")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.url.path), "the test's root outlived it")
    }

    func test_stopServer_leavesNoServerProcess_andNeverStartsItAgain() async throws {
        _ = try await connection.terminals()
        XCTAssertFalse(root.serverProcesses().isEmpty, "the test's server never started")

        try await connection.stopServer(within: 10)
        try await Task.sleep(nanoseconds: TestServerRoot.restartWindow)

        XCTAssertEqual(root.serverProcesses(), [], "the server outlived its stop, or its connection started it again")
    }

    func test_stopServer_givesUpAtItsDeadline_countedFromTheCall() async throws {
        connection.close()
        let fresh = ServerConnection(endpoint: endpoint)
        do {
            try await fresh.stopServer(within: 0.001)
            XCTFail("a stop finished inside a deadline too short to connect")
        } catch ServerError.stopFailed {}
        try await Task.sleep(nanoseconds: TestServerRoot.restartWindow)
        XCTAssertFalse(root.serverProcesses().isEmpty, "a stop past its deadline still stopped the server")
    }
}
