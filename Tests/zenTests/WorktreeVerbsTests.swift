import ControlProtocol
import Foundation
import LayoutKit
import ServerKit
import Testing
import ZenTermTestSupport
import os

@testable import WorktreeKit
@testable import zen

// Which configured workspace and worktree a worktree verb reaches, on canned git, with the layout given to it.
@Suite(.leakChecked, .serialized)
final class WorktreeVerbsTests {
    private let git = FakeRunner.install()
    private let root: URL
    private let repo: URL
    private let mainHead = "1111111111111111111111111111111111111111"
    private let featHead = "2222222222222222222222222222222222222222"
    private let layoutReads = LayoutReads()

    private final class LayoutReads: Sendable {
        private let reads = OSAllocatedUnfairLock(initialState: 0)

        var taken: Int { reads.withLock { $0 } }

        func record() { reads.withLock { $0 += 1 } }
    }

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("zen-worktree-verbs-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        repo = root.appendingPathComponent("repo", isDirectory: true)
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        git.repo(at: repo)
    }

    deinit {
        MachineCommand.runOverrideForTesting = nil
        try? FileManager.default.removeItem(at: root)
    }

    private var entry: Workspace { Workspace(title: "Repo", path: repo, tabs: [], env: [:], carry: [".env"]) }

    private func verbs(_ entries: [Workspace]? = nil, layout: ServerLayout? = nil) -> WorktreeVerbs {
        let reads = layoutReads
        let parent = WorktreeParent(
            entries: entries ?? [entry],
            layout: { () async throws(ZenFailure) -> ServerLayout in
                reads.record()
                guard let layout else { throw .noInstance("no server in this test") }
                return layout
            })
        return WorktreeVerbs(parent: parent)
    }

    private let noServer = VerbRoute.server(
        MachineServer(
            endpoint: ServerEndpoint(executable: URL(fileURLWithPath: "/nonexistent"), session: "none"), caller: nil))

    private func folder(_ path: String) throws -> URL {
        let folder = root.appendingPathComponent(path, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func worktrees(_ linked: [[String]], answeringIn extra: [URL] = []) {
        let records = [WorktreePorcelain.record(repo, head: mainHead, branch: "main")] + linked
        let answer = WorktreePorcelain.listing(records)
        let checkouts = records.compactMap { $0.first.map { URL(fileURLWithPath: String($0.dropFirst(9))) } }
        for folder in checkouts + extra {
            git.reply(WorktreePorcelain.argv, answer, in: folder)
        }
    }

    private func status(of checkout: URL, _ lines: String..., heads: [String]) {
        git.reply(
            ["git", "status", "--porcelain=v2", "--untracked-files=all", "-z"],
            lines.map { $0 + "\0" }.joined(), in: checkout)
        git.reply(["git", "rev-list", "--count", "HEAD", "--not", "--glob=refs/*"] + heads, "0", in: checkout)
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

    private func layout(_ workspace: LayoutDocument.Workspace, on machine: String?, caller: String) throws
        -> ServerLayout
    {
        ServerLayout(
            terminals: [try ServerTerminal.fixture(["address": caller])], machines: [],
            documents: [ServerLayout.Held(machine: machine, document: LayoutDocument(workspaces: [workspace]))],
            caller: caller)
    }

    private func workspace(
        _ folder: String, name: String, worktree: LayoutDocument.Worktree? = nil, terminal: String
    ) -> LayoutDocument.Workspace {
        LayoutDocument.Workspace(
            key: UUID(), folder: folder, configured: worktree == nil, name: name, pinnedName: nil, worktree: worktree,
            tabs: [
                LayoutDocument.Tab(
                    key: UUID(), name: nil, panes: .leaf(LayoutDocument.Terminal(cwd: folder, terminal: terminal)),
                    drawers: LayoutDocument.Drawers(), floats: [])
            ])
    }

    @Test func aFolderMissingFromTheWorkspacesFileIsRefused() async throws {
        let refused = await failure { _ = try await verbs([]).list(workspace: repo.path, cwd: "/") }

        #expect(
            refused
                == ServerLayout.failure(
                    .refused,
                    "\(repo.path) is not in the workspaces file. Worktrees are made from a configured workspace."))
    }

    @Test func listReturnsTheReposWorktrees() async throws {
        let feat = try folder("worktrees/feat-x")
        worktrees([
            WorktreePorcelain.record(feat, head: featHead, branch: "feat/x"),
            WorktreePorcelain.record(try folder("worktrees/held"), head: featHead, branch: nil, "locked"),
        ])

        let found = try await verbs().list(workspace: repo.path, cwd: "/").worktrees

        #expect(
            found == [
                .init(path: feat.path, branch: "feat/x", head: featHead, locked: false),
                .init(
                    path: root.appendingPathComponent("worktrees/held").path, branch: nil, head: featHead, locked: true),
            ])
    }

    @Test func aConfiguredTitleResolvesWhenNoLayoutCanBeRead() async throws {
        worktrees([])

        _ = try await verbs().list(workspace: "Repo", cwd: "/")

        #expect(layoutReads.taken == 1)
    }

    @Test func anAddressNamingAnotherMachinesOpenWorkspace_isRefused_evenWhenAnEntryHereHasIt() async throws {
        let open = workspace("/src/repo", name: "Repo", terminal: "air/t1")

        let refused = await failure {
            _ = try await verbs(layout: try layout(open, on: "air", caller: "air/t1")).list(workspace: "Repo", cwd: "/")
        }

        #expect(refused == ServerLayout.failure(.refused, "Repo is on air. Run zen worktree in a pane there."))
        #expect(!git.ran.contains { $0.argv == WorktreePorcelain.argv })
    }

    @Test func anOpenWorkspacesTitle_keepsItsEntry_whenAnotherEntrySharesItsCheckout() async throws {
        let twin = Workspace(title: "Twin", path: repo, tabs: [], env: [:])
        let open = workspace(repo.path, name: "Twin", terminal: "t1")

        let picked = try await verbs([entry, twin], layout: try layout(open, on: nil, caller: "t1")).parent
            .entry("Twin", holding: URL(fileURLWithPath: "/"))

        #expect(picked.title == "Twin")
    }

    @Test func theFolderThisRunsInReachesItsEntryWithoutReadingTheLayout() async throws {
        let sub = try folder("repo/src")
        worktrees([], answeringIn: [sub])

        _ = try await verbs().list(workspace: nil, cwd: sub.path)

        #expect(layoutReads.taken == 0)
    }

    @Test func twoEntriesHoldingTheFolderThisRunsInEquallyAreAmbiguous() async throws {
        worktrees([])

        let ambiguous = await failure {
            _ = try await verbs([entry, Workspace(title: "Twin", path: repo, tabs: [], env: [:])])
                .list(workspace: nil, cwd: repo.path)
        }

        #expect(ambiguous == ServerLayout.failure(.ambiguous, "\(repo.path) is in 2 configured workspaces."))
    }

    @Test func theWorkspaceArgumentWinsOverTheFolderThisRunsIn() async throws {
        let other = try folder("other")
        git.repo(at: other)
        worktrees([])
        let elsewhere = try folder("worktrees/other-x")
        git.reply(
            WorktreePorcelain.argv,
            WorktreePorcelain.listing([
                WorktreePorcelain.record(other, head: mainHead, branch: "main"),
                WorktreePorcelain.record(elsewhere, head: featHead, branch: "feat/x"),
            ]),
            in: other)

        let found = try await verbs([entry, Workspace(title: "Other", path: other, tabs: [], env: [:])])
            .list(workspace: other.path, cwd: repo.path).worktrees

        #expect(found.map(\.path) == [elsewhere.path])
    }

    @Test func anExactFolderWinsOverASymlinkTwinInTheWorkspacesFile() async throws {
        let link = root.appendingPathComponent("link", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: repo)
        git.repo(at: link)
        worktrees([], answeringIn: [link])
        let verbs = verbs([entry, Workspace(title: "Link", path: link, tabs: [], env: [:], carry: [])])

        for folder in [repo, link] {
            #expect(try await verbs.list(workspace: folder.path, cwd: "/").worktrees == [])
        }
    }

    @Test(.enabled(if: TemporaryVolume.isCaseInsensitive, "the temporary folder's volume is case-sensitive"))
    func aConfiguredFolderMatchesWhateverItsCaseIsSpelled() async throws {
        worktrees([])

        let found = try await verbs().list(workspace: root.appendingPathComponent("REPO").path, cwd: "/")

        #expect(found.worktrees == [])
    }

    @Test func anOpenWorktreesWorkspaceReachesItsParentsEntry() async throws {
        worktrees([])
        let open = workspace(
            "/elsewhere/feat-x", name: "Repo: feat-x",
            worktree: LayoutDocument.Worktree(parentTitle: "Repo", parentFolder: repo.path, name: "feat-x"),
            terminal: "t1")

        _ = try await verbs(layout: try layout(open, on: nil, caller: "t1")).list(workspace: nil, cwd: "/")

        #expect(layoutReads.taken == 1)
    }

    @Test func anotherMachinesWorkspaceIsRefused_andNamesWhereToRunIt() async throws {
        let open = workspace(repo.path, name: "Repo", terminal: "air/t1")

        let refused = await failure {
            _ = try await verbs(layout: try layout(open, on: "air", caller: "air/t1")).list(workspace: nil, cwd: "/")
        }

        #expect(refused == ServerLayout.failure(.refused, "Repo is on air. Run zen worktree in a pane there."))
    }

    @Test func removeByFolderNameTakesTheWorktreeInThatFolder() async throws {
        let feat = try folder("worktrees/feat-x")
        worktrees([WorktreePorcelain.record(feat, head: featHead, branch: "feat/x")])
        status(of: feat, heads: [mainHead])

        let found = try await verbs().removable(.name("feat-x"), workspace: repo.path, cwd: "/")

        #expect(found.worktree.path == feat)
        #expect(found.state?.isClean == true)
    }

    @Test func removeByPathFindsThePathsRepoOverTheFolderThisRunsIn() async throws {
        let other = try folder("other")
        let feat = try folder("worktrees/feat-x")
        worktrees([WorktreePorcelain.record(feat, head: featHead, branch: "feat/x")])
        status(of: feat, heads: [mainHead])

        let found = try await verbs([entry, Workspace(title: "Other", path: other, tabs: [], env: [:])])
            .removable(.path(feat.path), workspace: nil, cwd: other.path)

        #expect(found.entry.title == "Repo")
        #expect(found.worktree.path == feat)
    }

    @Test func removeByNamePrefersTheBranchOverAnotherWorktreesFolder() async throws {
        let onBranch = try folder("worktrees/feat-y")
        let inFolder = try folder("elsewhere/feat-y")
        worktrees([
            WorktreePorcelain.record(onBranch, head: featHead, branch: "feat-y"),
            WorktreePorcelain.record(inFolder, head: featHead, branch: "other"),
        ])
        status(of: onBranch, heads: [mainHead, featHead])

        let found = try await verbs().removable(.name("feat-y"), workspace: repo.path, cwd: "/")

        #expect(found.worktree.path == onBranch)
    }

    @Test func removeByAFolderNameTwoWorktreesShareIsAmbiguous() async throws {
        let ours = try folder("worktrees/feat-x")
        let twin = try folder("elsewhere/feat-x")
        worktrees([
            WorktreePorcelain.record(ours, head: featHead, branch: "feat/x"),
            WorktreePorcelain.record(twin, head: featHead, branch: "other"),
        ])

        let refused = await failure { _ = try await verbs().removable(.name("feat-x"), workspace: repo.path, cwd: "/") }

        #expect(refused == ServerLayout.failure(.ambiguous, "feat-x names 2 worktrees: \(ours.path), \(twin.path)."))
    }

    @Test func removeRefusesALockedWorktreeEvenWithForce() async throws {
        let feat = try folder("worktrees/feat-x")
        worktrees([WorktreePorcelain.record(feat, head: featHead, branch: "feat/x", "locked")])
        status(of: feat, heads: [mainHead])

        let refused = await failure {
            try await verbs().remove(.name("feat/x"), workspace: repo.path, cwd: "/", force: true, through: noServer)
        }

        #expect(refused == ServerLayout.failure(.refused, "feat-x is locked. Unlock it before removing it."))
        #expect(!git.ran.contains { $0.argv.starts(with: ["git", "worktree", "remove"]) })
    }

    @Test func removeOfABranchWithNoWorktreeIsNotFound() async throws {
        worktrees([])

        let missing = await failure {
            _ = try await verbs().removable(.name("feat/none"), workspace: repo.path, cwd: "/")
        }

        #expect(
            missing
                == ServerLayout.failure(.notFound, "Repo has no worktree on a branch or in a folder named feat/none."))
    }

    @Test func anInvalidBranchFailsWithTheStoresMessage_andCreatesNothing() async throws {
        let failed = await failure {
            _ = try await verbs().create(.newBranch("feat..x", .defaultBranch), workspace: repo.path, cwd: "/")
        }

        #expect(failed == ServerLayout.failure(.failed, "feat..x is not a branch name git will take."))
        #expect(
            !git.ran.contains {
                $0.argv.starts(with: ["git", "worktree", "add"]) || $0.argv.starts(with: ["git", "branch"])
            })
    }
}
