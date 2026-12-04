import Darwin
import ServerTestSupport
import XCTest

@testable import ServerKit
@testable import ServerTestSupport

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

    func test_theSweepEndsOnlyRootsWhoseOwnerIsDead() async throws {
        let parent = URL(fileURLWithPath: "/tmp/zw-\(UUID().uuidString.prefix(8).lowercased())")
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        let abandoned = try TestServerRoot(in: parent, owner: try deadPID())
        let live = try TestServerRoot(in: parent, owner: getpid())
        let unowned = try TestServerRoot(in: parent, owner: try deadPID())
        try FileManager.default.removeItem(at: unowned.url.appendingPathComponent(TestServerRoot.ownerFile))
        let connections = [abandoned, live, unowned].map { ServerConnection(endpoint: $0.endpoint) }
        for connection in connections { try await connection.connect() }
        for connection in connections { connection.close() }
        defer { [abandoned, live, unowned].forEach { $0.end() } }

        TestServerRoot.sweepAbandoned(in: parent)

        XCTAssertEqual(abandoned.serverProcesses(), [], "the dead owner's server is still running")
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: abandoned.url.path), "the dead owner's root is still there")
        XCTAssertFalse(live.serverProcesses().isEmpty, "the sweep stopped a live owner's server")
        XCTAssertFalse(unowned.serverProcesses().isEmpty, "the sweep stopped a root without an owner file")
    }

    private func deadPID() throws -> pid_t {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try process.run()
        process.waitUntilExit()
        let pid = process.processIdentifier
        XCTAssertEqual(kill(pid, 0), -1)
        return pid
    }
}
