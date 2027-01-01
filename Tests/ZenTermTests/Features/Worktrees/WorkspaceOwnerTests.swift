import Foundation
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

// Which folder stands for the workspace a shell is in, on canned git.
@Suite(.leakChecked, .serialized, .fakeRunner)
nonisolated final class WorkspaceOwnerTests {
    private let git = FakeRunnerScope.current
    private let root: URL
    private let repo: URL
    private let linked: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("zen-workspace-owner-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        repo = root.appendingPathComponent("repo", isDirectory: true)
        linked = root.appendingPathComponent("worktrees/feat-a", isDirectory: true)
        for folder in [repo, linked] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data().write(to: folder.appendingPathComponent(".git"))
        }
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    private func owner(of folder: URL, among entries: [URL] = []) throws -> String {
        let entries = entries.map { Workspace(title: "Entry", path: $0, tabs: [], env: [:]) }
        return try WorkspaceStore.owner(of: folder, among: entries).path
    }

    private func checkouts(answeringIn shell: URL) {
        let records = [repo, linked].map {
            WorktreePorcelain.record($0, head: "1111111111111111111111111111111111111111", branch: nil)
        }
        git.reply(WorktreePorcelain.argv, WorktreePorcelain.listing(records), in: shell)
    }

    @Test @concurrent func everyCheckoutAndSubfolderOfARepoStandsForItsMainCheckout_whateverIsConfigured() async throws
    {
        git.repo(at: repo)
        git.repo(at: linked)

        for shell in [repo, repo.appendingPathComponent("Sources"), linked, linked.appendingPathComponent("Sources")] {
            checkouts(answeringIn: shell)
            #expect(try owner(of: shell, among: [root, linked]) == repo.path, "\(shell.path)")
        }
    }

    @Test @concurrent func aBareRepoGitCannotPlaceStillAnswersWithItsCheckouts() async throws {
        git.reply(FakeRunner.factsArgv, "", exitingWith: 1)
        checkouts(answeringIn: root)

        #expect(try owner(of: root) == repo.path)
    }

    @Test @concurrent func outsideGitTheDeepestEntryHoldingTheFolderStandsForIt_elseTheFolder() async throws {
        let notes = root.appendingPathComponent("notes", isDirectory: true)
        let daily = notes.appendingPathComponent("daily", isDirectory: true)

        #expect(try owner(of: daily, among: [root, notes, repo]) == notes.path)
        #expect(try owner(of: daily, among: [repo, root.appendingPathComponent("note")]) == daily.path)
    }

    @Test @concurrent func aCheckoutGitCannotPlaceIsAnError_notAFolderOfItsOwn() async throws {
        let shell = linked.appendingPathComponent("Sources", isDirectory: true)

        #expect(
            throws: WorkspaceStore.StoreError.checkoutUnread(
                shell.path, reason: "its repository is missing or out of reach.")
        ) { try owner(of: shell) }

        git.fail(FakeRunner.factsArgv, with: Subprocess.TimedOut())
        git.fail(WorktreePorcelain.argv, with: Subprocess.TimedOut())
        #expect(
            throws: WorkspaceStore.StoreError.checkoutUnread(shell.path, reason: "git timed out after 30 seconds.")
        ) { try owner(of: shell) }
    }

    @Test @concurrent func aRepoGitFindsButCannotListIsNotCalledMissing() async throws {
        git.repo(at: linked)
        git.fail(WorktreePorcelain.argv, with: Subprocess.TimedOut())

        #expect(
            throws: WorkspaceStore.StoreError.checkoutUnread(linked.path, reason: "git didn't list its checkouts.")
        ) { try owner(of: linked) }
    }

    @Test @concurrent func aMachineWithNoGitStillPlacesAFolderOutsideACheckout_andRefusesOneInside() async throws {
        git.reply(["xcode-select", "-p"], exitingWith: 2)
        let notes = root.appendingPathComponent("notes", isDirectory: true)

        #expect(try owner(of: notes) == notes.path)
        #expect(
            throws: WorkspaceStore.StoreError.checkoutUnread(linked.path, reason: "git is not available.")
        ) { try owner(of: linked) }
    }
}
