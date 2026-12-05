import ServerTestSupport
import XCTest

// A test's server stops for good: one left running is detached through launchd and outlives the test run.
final class ServerTeardownTests: ServedSurfaceTestCase {
    // Past every reconnect a still-open connection makes after a stop, and the core it would start.
    private let restartWindow: UInt64 = 3_000_000_000

    func test_endingTheServer_leavesNoServerProcessAndNoRoot() async throws {
        _ = try await served("exec sleep 300")
        XCTAssertFalse(root.serverProcesses().isEmpty, "the test's server never started")

        await endServer()
        try await Task.sleep(nanoseconds: restartWindow)

        XCTAssertEqual(root.serverProcesses(), [], "a server outlived the test's teardown")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.url.path), "the test's root outlived it")
    }

    func test_stopServer_leavesNoServerProcess_andNeverStartsItAgain() async throws {
        _ = try await connection.terminals()
        XCTAssertFalse(root.serverProcesses().isEmpty, "the test's server never started")

        try await connection.stopServer(within: 10)
        try await Task.sleep(nanoseconds: restartWindow)

        XCTAssertEqual(root.serverProcesses(), [], "the server outlived its stop, or its connection started it again")
    }
}
