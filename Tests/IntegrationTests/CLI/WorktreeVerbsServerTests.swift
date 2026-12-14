import ControlProtocol
import Foundation
import LayoutKit
import ServerKit
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import WorktreeKit
@testable import zen

@MainActor
@Suite(.leakChecked, .serialized, ServerSuite.serverBuilt, .testServer)
final class WorktreeVerbsServerTests: ServerSuite {
    @Test func createCarriesFilesAndRemoveClosesOnlyTheWorktreesWorkspace() async throws {
        let git = FakeRunner.install()
        let worktrees = root.scratch.resolvingSymlinksInPath().appendingPathComponent("worktrees")
        WorktreeStore.rootOverrideForTesting = worktrees
        defer {
            WorktreeStore.rootOverrideForTesting = nil
            MachineCommand.runOverrideForTesting = nil
        }
        let repo = root.scratch.resolvingSymlinksInPath().appendingPathComponent("repo")
        let parent = worktrees.appendingPathComponent(WorktreeStore.directoryName(for: repo))
        let checkout = parent.appendingPathComponent("feat-x")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: checkout, withIntermediateDirectories: true)
        try "EXAMPLE=1\n".write(to: repo.appendingPathComponent(".env"), atomically: true, encoding: .utf8)
        let head = String(repeating: "1", count: 40)
        stubCreation(git, repo: repo, checkout: checkout, head: head)

        let machine = MachineServer(endpoint: root.endpoint, caller: nil)
        let entry = Workspace(title: "Repo", path: repo, tabs: [], env: [:], carry: [".env"])
        let verbs = WorktreeVerbs(
            parent: WorktreeParent(
                entries: [entry],
                layout: { () async throws(ZenFailure) -> ServerLayout in
                    throw .noInstance("The worktree was resolved from its folder.")
                }))
        let created = try await verbs.create(.newBranch("feat-x", .currentCheckout), workspace: nil, cwd: repo.path)

        #expect(created.made.worktree.path.path == checkout.path)
        #expect(created.made.carry.carried == [".env"])
        #expect(try String(contentsOf: checkout.appendingPathComponent(".env"), encoding: .utf8) == "EXAMPLE=1\n")
        #expect(try await connection.document(named: LayoutDocument.name).version == 0)

        let listing = WorktreePorcelain.listing([
            WorktreePorcelain.record(repo, head: head, branch: "main"),
            WorktreePorcelain.record(checkout, head: head, branch: "feat-x"),
        ])
        git.reply(WorktreePorcelain.argv, listing, in: repo)
        git.reply(WorktreePorcelain.argv, listing, in: checkout)
        let status = ["git", "status", "--porcelain=v2", "--untracked-files=all", "-z"]
        git.reply(status, "? notes.txt\0", in: checkout)
        git.reply(["git", "rev-list", "--count", "HEAD", "--not", "--glob=refs/*", head], "0", in: checkout)
        let remove = ["git", "worktree", "remove", "--force", checkout.path]
        git.reply(remove, in: repo)

        let sleeper = try await connection.run(
            TerminalRunRequest(argv: ["/bin/sleep", "60"], cwd: checkout.path))
        let held = LayoutDocument.Workspace(
            key: UUID(), folder: checkout.path, configured: false, name: "Repo: feat-x", pinnedName: nil,
            worktree: LayoutDocument.Worktree(parentTitle: "Repo", parentFolder: repo.path, name: "feat-x"),
            tabs: [
                LayoutDocument.Tab(
                    key: UUID(), name: nil,
                    panes: .leaf(LayoutDocument.Terminal(cwd: checkout.path, terminal: sleeper.address)),
                    drawers: LayoutDocument.Drawers(), floats: []),
                LayoutDocument.Tab(
                    key: UUID(), name: nil, panes: .leaf(LayoutDocument.Terminal(cwd: checkout.path)),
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

        await #expect(throws: ZenFailure.self) {
            try await verbs.remove(
                .name("feat-x"), workspace: nil, cwd: repo.path, force: false, through: .server(machine))
        }
        #expect(!git.ran.contains { $0.argv == remove })

        try await verbs.remove(.name("feat-x"), workspace: nil, cwd: repo.path, force: true, through: .server(machine))

        #expect(git.ran.contains { $0.argv == remove && $0.folder == repo })
        let stored = try await connection.document(named: LayoutDocument.name)
        #expect(try LayoutDocument.decode(stored.json ?? Data()).workspaces.map(\.key) == [other.key])
        #expect(!(try await connection.terminals()).contains { $0.address == sleeper.address && $0.isLive })
    }

    private func stubCreation(_ git: FakeRunner, repo: URL, checkout: URL, head: String) {
        git.repo(at: repo)
        for args in [
            ["check-ref-format", "refs/heads/feat-x"],
            ["rev-parse", "--verify", "--quiet", "HEAD"],
            ["rev-parse", "HEAD^{commit}"],
        ] {
            git.reply(["git"] + args, head, in: repo)
        }
        git.reply(["git", "branch", "--no-track", "--", "feat-x", "HEAD"], in: repo)
        git.reply(["git", "worktree", "add", checkout.path, "feat-x"], in: repo)
        git.reply(["git", "rev-parse", "HEAD"], head, in: checkout)
        git.reply(["git", "--literal-pathspecs", "ls-files", "-z", "--", ".env"], in: repo)
        git.reply(
            WorktreePorcelain.argv,
            WorktreePorcelain.listing([
                WorktreePorcelain.record(repo, head: head, branch: "main")
            ]), in: repo)
        git.reply(["mkdir", "-p", checkout.deletingLastPathComponent().path])
        git.reply(["mkdir", checkout.path])
        for script in [CarryScript.factsScript, CarryScript.copyScript] {
            git.answerScript(script) { args in
                Subprocess.run(URL(fileURLWithPath: "/bin/sh"), ["-c", script, "sh"] + args, timeout: 10)
                    .mapError { $0 as Error }
            }
        }
    }
}
