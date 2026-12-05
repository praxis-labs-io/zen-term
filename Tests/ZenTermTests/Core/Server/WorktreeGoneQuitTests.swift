import ServerKit
import ServerTestSupport
import TerminalKit
import XCTest

@testable import ZenTerm

@MainActor
final class WorktreeGoneQuitTests: XCTestCase {
    private var root: TestServerRoot!
    private var server: TerminalServer?

    override func setUp() async throws {
        try await super.setUp()
        try XCTSkipUnless(
            FileManager.default.isExecutableFile(atPath: TestServerRoot.executable.path),
            "build ZenTerm Server with bin/build-zenterm-server to run the server tests")
        root = try TestServerRoot()
    }

    override func tearDown() async throws {
        server?.close()
        root?.end()
        try await super.tearDown()
    }

    func test_aBuildWhoseWorktreeIsGone_stopsItsSessionOnQuit_andLeavesNoState() async throws {
        let built = try await buildWithLiveSession()
        try FileManager.default.removeItem(at: built.worktree)

        await quit(built)
        try await Task.sleep(nanoseconds: TestServerRoot.restartWindow)

        XCTAssertEqual(root.serverProcesses(), [], "the session outlived its build's quit")
        XCTAssertFalse(FileManager.default.fileExists(atPath: built.state.path), "the session's state outlived it")
    }

    func test_aBuildWhoseWorktreeExists_leavesItsSessionRunningOnQuit() async throws {
        let built = try await buildWithLiveSession()

        await quit(built)
        try await Task.sleep(nanoseconds: TestServerRoot.restartWindow)

        XCTAssertFalse(root.serverProcesses().isEmpty, "quit stopped the session of a build whose worktree exists")
        XCTAssertTrue(FileManager.default.fileExists(atPath: built.state.path), "quit removed the session's state")
    }

    func test_aBuildWhoseWorktreeIsGone_removesTheStateOfASessionItCannotReach() async throws {
        let built = try await buildWithLiveSession()
        server?.close()
        try ServerEndpoint(
            executable: TestServerRoot.executable, session: built.session, environment: root.endpoint.environment
        ).stop()
        XCTAssertTrue(FileManager.default.fileExists(atPath: built.state.path), "a stopped session kept no state")
        try FileManager.default.removeItem(at: built.worktree)
        server = TerminalServer(
            executable: built.worktree.appendingPathComponent("Server/zenterm-server"), session: built.session,
            environment: root.endpoint.environment)

        await quit(built)

        XCTAssertFalse(FileManager.default.fileExists(atPath: built.state.path), "the session's state outlived it")
    }

    private struct BuiltWorktree {
        let worktree: URL
        let build: URL
        let session: String
        let environment: [String: String]
        var state: URL { WorktreeServerSessions.stateFolder(of: session, environment: environment) }
    }

    // The worktree holds its own copy of the server binary, so removing it leaves the session no `hc` to stop it with.
    private func buildWithLiveSession() async throws -> BuiltWorktree {
        let worktree = root.scratch.appendingPathComponent("wt")
        let build = worktree.appendingPathComponent(".build/arm64-apple-macosx/debug/ZenTerm")
        let binary = worktree.appendingPathComponent("Server/zenterm-server")
        try FileManager.default.createDirectory(
            at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: TestServerRoot.executable.resolvingSymlinksInPath(), to: binary)
        let session = try XCTUnwrap(WorktreeServerSessions.session(of: build))
        let environment = ProcessInfo.processInfo.environment.merging(root.endpoint.environment) { $1 }
        let server = TerminalServer(executable: binary, session: session, environment: root.endpoint.environment)
        self.server = server
        _ = try await server.liveTerminals()
        let built = BuiltWorktree(worktree: worktree, build: build, session: session, environment: environment)
        XCTAssertFalse(root.serverProcesses().isEmpty, "the build's session never started")
        XCTAssertTrue(FileManager.default.fileExists(atPath: built.state.path), "the session kept no state")
        return built
    }

    private func quit(_ built: BuiltWorktree) async {
        guard let server else { return }
        await WorktreeServerSessions.endIfWorktreeGone(
            server, build: built.build, bundleURL: built.build.deletingLastPathComponent(), session: built.session,
            environment: built.environment)
    }
}
