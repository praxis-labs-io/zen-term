import Foundation
import ServerKit
import ServerTestSupport
import TerminalKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

@Suite(
    .leakChecked,
    .serialized,
    .enabled(
        if: FileManager.default.isExecutableFile(atPath: TestServerRoot.executable.path),
        "build ZenTerm Server with bin/build-zenterm-server to run the server tests"),
    .testServer)
@MainActor
final class LaunchSweepTests {
    private let root: TestServerRoot
    private var environment: [String: String] {
        ProcessInfo.processInfo.environment.merging(root.endpoint.environment) { $1 }
    }

    init() throws {
        root = try #require(TestServerRoot.current)
    }

    @Test func aWorktreeRemovedByGitAfterItsBuildQuit_hasItsSessionStoppedAtTheNextLaunch() async throws {
        let repo = try GitFixture.makeRepo(at: root.scratch.appendingPathComponent("repo"))
        let worktree = root.scratch.appendingPathComponent("wt")
        try GitFixture.write("Server/\n", to: repo.appendingPathComponent(".git/info/exclude"))
        try GitFixture.run(["worktree", "add", "-q", "-b", "wt", worktree.path], in: repo)
        let build = try makeWorktreeBuild(in: worktree)
        let binary = worktree.appendingPathComponent("Server/zenterm-server")
        try FileManager.default.createDirectory(
            at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: TestServerRoot.executable.resolvingSymlinksInPath(), to: binary)
        let session = try #require(WorktreeServerSessions.session(of: build))
        let state = ServerIdentity.stateFolder(of: session, environment: environment)
        WorktreeServerSessions.record(build, session: session, environment: environment)
        let server = TerminalServer(executable: binary, session: session, environment: root.endpoint.environment)
        _ = try await server.liveTerminals()
        server.close()
        try #require(!root.serverProcesses().isEmpty, "the build's session never started")

        try GitFixture.run(["worktree", "remove", worktree.path], in: repo)
        await sweep()

        await waitUntil("the session to stop", timeout: .seconds(10)) { root.serverProcesses().isEmpty }
        #expect(!FileManager.default.fileExists(atPath: state.path), "the session's state outlived it")
    }

    private func sweep() async {
        let environment = environment
        let instances = root.scratch.appendingPathComponent("instances")
        await Task.detached {
            WorktreeServerSessions.endOrphaned(
                stoppingWith: TestServerRoot.executable, environment: environment, instances: instances)
        }.value
    }
}
