import ControlProtocol
import Foundation
import LayoutKit
import ServerKit
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import WorktreeKit
@testable import zen

// The worktree verbs with no app, on real git and a test's own server: create writes no layout, and remove closes
// the worktree's workspace in the server's document and ends its terminals.
@MainActor
@Suite(
    .leakChecked, .serialized,
    .enabled(if: FileManager.default.isExecutableFile(atPath: TestServerRoot.executable.path)))
final class WorktreeVerbsServerTests {
    private let root: TestServerRoot
    private let repo: URL
    private let config: URL

    init() throws {
        root = try TestServerRoot()
        let scratch = root.scratch.resolvingSymlinksInPath()
        repo = scratch.appendingPathComponent("repo", isDirectory: true)
        config = scratch.appendingPathComponent("config", isDirectory: true)
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        WorktreeStore.rootOverrideForTesting = root.scratch.appendingPathComponent("worktrees", isDirectory: true)
    }

    deinit {
        WorktreeStore.rootOverrideForTesting = nil
    }

    private func git(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["git", "-C", repo.path] + arguments
        process.environment = ["PATH": "/usr/bin:/bin", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0, "git \(arguments)")
    }

    private func makeRepo() throws {
        try git(["init", "--initial-branch=main"])
        try git(["config", "user.email", "test@example.com"])
        try git(["config", "user.name", "Test"])
        try Data(".env\n".utf8).write(to: repo.appendingPathComponent(".gitignore"))
        try git(["add", "."])
        try git(["commit", "-m", "first"])
        try Data("SECRET=1\n".utf8).write(to: repo.appendingPathComponent(".env"))
        try Data("[Repo]\npath = \(repo.path)\ncarry = .env\n".utf8)
            .write(to: config.appendingPathComponent("workspaces"))
    }

    private func failure(_ work: () async throws -> Void) async -> ZenFailure? {
        do {
            try await work()
            return nil
        } catch let failure as ZenFailure {
            return failure
        } catch {
            Issue.record("not a ZenFailure: \(error)")
            return nil
        }
    }

    @Test func createMakesTheWorktreeWithItsCarry_andRemoveClosesItsWorkspaceAndEndsItsTerminal() async throws {
        defer { root.end() }
        try makeRepo()
        let connection = root.connection()
        try await connection.connect()
        let server = MachineServer(endpoint: root.endpoint, caller: nil)
        let verbs = WorktreeVerbs(parent: .reading(through: server, configFolder: config))

        let (entry, made) = try await verbs.create(
            .newBranch("feat-x", .currentCheckout), workspace: nil, cwd: repo.path)

        #expect(entry.title == "Repo")
        #expect(made.carry.carried == [".env"])
        #expect(FileManager.default.fileExists(atPath: made.worktree.path.appendingPathComponent(".env").path))
        #expect(try await connection.document(named: LayoutDocument.name).version == 0, "create writes no layout")

        let sleeper = try await connection.run(
            TerminalRunRequest(argv: ["/bin/sleep", "60"], cwd: made.worktree.path.path))
        let held = LayoutDocument.Workspace(
            key: UUID(), folder: made.worktree.path.path, configured: false, name: "Repo: feat-x", pinnedName: nil,
            worktree: LayoutDocument.Worktree(parentTitle: "Repo", parentFolder: repo.path, name: "feat-x"),
            tabs: [
                LayoutDocument.Tab(
                    key: UUID(), name: nil,
                    panes: .leaf(LayoutDocument.Terminal(cwd: made.worktree.path.path, terminal: sleeper.address)),
                    drawers: LayoutDocument.Drawers(), floats: []),
                LayoutDocument.Tab(
                    key: UUID(), name: nil, panes: .leaf(LayoutDocument.Terminal(cwd: made.worktree.path.path)),
                    drawers: LayoutDocument.Drawers(), floats: []),
            ])
        let other = LayoutDocument.Workspace(
            key: UUID(), folder: repo.path, configured: true, name: "Repo", pinnedName: nil, worktree: nil,
            tabs: [
                LayoutDocument.Tab(
                    key: UUID(), name: nil, panes: .leaf(LayoutDocument.Terminal(cwd: repo.path)),
                    drawers: LayoutDocument.Drawers(), floats: [])
            ])
        _ = try await connection.setDocument(
            named: LayoutDocument.name,
            json: try LayoutDocument(workspaces: [held, other], core: connection.coreID).encoded(), version: 0)

        try Data("draft\n".utf8).write(to: made.worktree.path.appendingPathComponent("notes.txt"))
        let refused = await failure {
            try await verbs.remove(
                .name("feat-x"), workspace: nil, cwd: repo.path, force: false, through: .server(server))
        }
        #expect(refused?.exitCode == ZenFailure.appErrorCode)
        #expect(refused?.message.hasPrefix("Removing feat-x would") == true)
        #expect(refused?.message.contains("lose 1 uncommitted file.") == true)
        #expect(FileManager.default.fileExists(atPath: made.worktree.path.path))

        try await verbs.remove(.name("feat-x"), workspace: nil, cwd: repo.path, force: true, through: .server(server))

        #expect(!FileManager.default.fileExists(atPath: made.worktree.path.path))
        let stored = try await connection.document(named: LayoutDocument.name)
        #expect(try LayoutDocument.decode(stored.json ?? Data()).workspaces.map(\.key) == [other.key])
        #expect(!(try await connection.terminals()).contains { $0.address == sleeper.address && $0.isLive })
    }
}
