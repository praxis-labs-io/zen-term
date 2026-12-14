import Darwin
import XCTest
import ZenTermTestSupport

@testable import ServerKit
@testable import ServerTestSupport

// A cancelled run's roots are ended by the next run, and nothing else is.
final class TestServerRootSweepTests: XCTestCase {
    @MainActor
    func test_theSweepEndsOnlyRootsWhoseOwnerIsDead() async throws {
        try XCTSkipUnless(
            FileManager.default.isExecutableFile(atPath: TestServerRoot.executable.path),
            "build ZenTerm Server with bin/build-zenterm-server to run the server tests")
        let parent = URL(fileURLWithPath: "/tmp/zw-\(UUID().uuidString.prefix(8).lowercased())")
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        var roots: [TestServerRoot] = []
        defer {
            for root in roots { root.end() }
            try? FileManager.default.removeItem(at: parent)
        }
        let abandoned = try TestServerRoot(in: parent, owner: try deadPID())
        roots.append(abandoned)
        let live = try TestServerRoot(in: parent, owner: getpid())
        roots.append(live)
        try FileManager.default.removeItem(at: live.url.appendingPathComponent(TestServerRoot.ownerFile))
        try Data("0\n/nonexistent/zenterm-server\n".utf8).write(
            to: abandoned.url.appendingPathComponent(TestServerRoot.ownerFile))
        let legacyDead = parent.appendingPathComponent("zs-0a1b2c3d")
        try FileManager.default.createDirectory(at: legacyDead, withIntermediateDirectories: true)
        try Data("\(try deadPID())\n\(TestServerRoot.executable.path)\n".utf8).write(
            to: legacyDead.appendingPathComponent(TestServerRoot.ownerFile))
        let legacyUnowned = parent.appendingPathComponent("zs-4e5f6a7b")
        try FileManager.default.createDirectory(
            at: legacyUnowned.appendingPathComponent("s/zenterm-server"), withIntermediateDirectories: true)
        let other = TestServerRoot.endpoint(
            at: abandoned.url, session: "build-0000", executable: TestServerRoot.executable)
        for endpoint in [live.endpoint, abandoned.endpoint, other] {
            let connection = ServerConnection(endpoint: endpoint)
            try await connection.connect()
            connection.close()
        }

        TestServerRoot.sweepAbandoned(in: parent)

        XCTAssertEqual(abandoned.serverProcesses(), [], "a server of the dead owner's root is still running")
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: abandoned.url.path), "the dead owner's root is still there")
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: legacyDead.path), "a dead owner's legacy root is still there")
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: legacyUnowned.path), "the sweep removed an ownerless legacy root")
        XCTAssertFalse(live.serverProcesses().isEmpty, "the sweep stopped a live owner's server")
    }

    private func deadPID() throws -> pid_t {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(kill(process.processIdentifier, 0), -1)
        return process.processIdentifier
    }
}
