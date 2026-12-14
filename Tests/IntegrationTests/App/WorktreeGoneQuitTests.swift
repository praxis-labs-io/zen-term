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
final class WorktreeGoneQuitTests {
    private let root: TestServerRoot
    private var server: TerminalServer?

    init() throws {
        root = try #require(TestServerRoot.current)
    }

    isolated deinit {
        server?.close()
    }

    @Test func aBuildWhoseWorktreeIsGone_stopsItsSessionOnQuit_andLeavesNoState() async throws {
        let built = try await buildWithLiveSession()
        try FileManager.default.removeItem(at: built.worktree)

        await quit(built)

        await waitUntil("the session to exit", timeout: .seconds(15)) { root.serverProcesses().isEmpty }
        #expect(!FileManager.default.fileExists(atPath: built.state.path), "the session's state outlived it")
    }

    @Test func aBuildWhoseWorktreeExists_leavesItsSessionRunningOnQuit() async throws {
        let worktree = root.scratch.appendingPathComponent("wt")
        let build = worktree.appendingPathComponent(".build/arm64-apple-macosx/debug/ZenTerm")
        try FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: true)
        let reached = root.scratch.appendingPathComponent("reached")
        let hc = root.scratch.appendingPathComponent("hc")
        try "#!/bin/sh\ntouch '\(reached.path)'\nexit 1\n".write(to: hc, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hc.path)
        let session = try #require(WorktreeServerSessions.session(of: build))
        let server = TerminalServer(executable: hc, session: session)
        self.server = server

        await WorktreeServerSessions.endIfWorktreeGone(
            server, build: build, bundleURL: build.deletingLastPathComponent(), session: session, environment: [:])

        #expect(
            !FileManager.default.fileExists(atPath: reached.path),
            "quit stopped the session of a build whose worktree exists")
    }

    private struct BuiltWorktree {
        let worktree: URL
        let build: URL
        let session: String
        let environment: [String: String]
        var state: URL { ServerIdentity.stateFolder(of: session, environment: environment) }
    }

    // The worktree holds its own copy of the server binary, so removing it leaves the session no `hc` to stop it with.
    private func buildWithLiveSession() async throws -> BuiltWorktree {
        let worktree = root.scratch.appendingPathComponent("wt")
        let build = worktree.appendingPathComponent(".build/arm64-apple-macosx/debug/ZenTerm")
        let binary = worktree.appendingPathComponent("Server/zenterm-server")
        try FileManager.default.createDirectory(
            at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: TestServerRoot.executable.resolvingSymlinksInPath(), to: binary)
        let session = try #require(WorktreeServerSessions.session(of: build))
        let environment = ProcessInfo.processInfo.environment.merging(root.endpoint.environment) { $1 }
        let server = TerminalServer(executable: binary, session: session, environment: root.endpoint.environment)
        self.server = server
        _ = try await server.liveTerminals()
        let built = BuiltWorktree(worktree: worktree, build: build, session: session, environment: environment)
        #expect(!root.serverProcesses().isEmpty, "the build's session never started")
        #expect(FileManager.default.fileExists(atPath: built.state.path), "the session kept no state")
        return built
    }

    private func quit(_ built: BuiltWorktree) async {
        guard let server else { return }
        await WorktreeServerSessions.endIfWorktreeGone(
            server, build: built.build, bundleURL: built.build.deletingLastPathComponent(), session: built.session,
            environment: built.environment)
    }
}
