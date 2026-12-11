import Foundation
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

// Which configured workspace a shell's folder reaches for a worktree command, on canned git.
@Suite(.leakChecked, .serialized)
final class ControlWorktreeEntryTests {
    private let git = FakeRunner.install()
    private let root: URL
    private let repo: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("zt-worktree-entry-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        repo = root.appendingPathComponent("repo", isDirectory: true)
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    }

    deinit {
        MachineCommand.runOverrideForTesting = nil
        try? FileManager.default.removeItem(at: root)
    }

    private func folder(_ path: String) throws -> URL {
        let folder = root.appendingPathComponent(path, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func entry(_ title: String, at path: URL) -> Workspace {
        Workspace(title: title, path: path, tabs: [], env: [:])
    }

    // What `git worktree list` answers from a folder of the repo: the main checkout first, then each linked one.
    private func checkouts(_ folders: URL..., answeringIn shell: URL) {
        let records = folders.map {
            WorktreePorcelain.record($0, head: "1111111111111111111111111111111111111111", branch: nil)
        }
        git.reply(WorktreePorcelain.argv, WorktreePorcelain.listing(records), in: shell)
    }

    private func titles(holding folder: URL, among entries: [Workspace]) -> [String] {
        ControlResponder.entries(holding: folder, among: entries).map(\.title)
    }

    @Test func aSubfolderOfTheRepoReachesTheRepoEntry() throws {
        let sources = try folder("repo/Sources")
        checkouts(repo, answeringIn: sources)

        #expect(titles(holding: sources, among: [entry("Repo", at: repo)]) == ["Repo"])
    }

    @Test func aLinkedWorktreesFolderReachesItsReposEntry() throws {
        let linked = try folder("worktrees/feat-a")
        checkouts(repo, linked, answeringIn: linked)

        #expect(titles(holding: linked, among: [entry("Repo", at: repo)]) == ["Repo"])
    }

    @Test func anEntryAboveTheShellsRepoDoesNotClaimIt() {
        checkouts(repo, answeringIn: repo)

        #expect(titles(holding: repo, among: [entry("Root", at: root)]) == [])
    }

    @Test func twoEntriesHoldingTheFolderEquallyAreBothReturned() {
        checkouts(repo, answeringIn: repo)

        #expect(titles(holding: repo, among: [entry("Repo", at: repo), entry("Twin", at: repo)]) == ["Repo", "Twin"])
    }

    @Test func aLinkedWorktreesSubfolderReachesTheEntryOnTheSameSubfolderOfTheRepo() throws {
        let package = try folder("repo/packages/app")
        let linked = try folder("worktrees/feat-a")
        let shell = try folder("worktrees/feat-a/packages/app")
        checkouts(repo, linked, answeringIn: shell)

        let entries = [entry("Repo", at: repo), entry("App", at: package)]

        #expect(titles(holding: shell, among: entries) == ["App"])
    }

    @Test(.enabled(if: TemporaryVolume.isCaseInsensitive, "the temporary folder's volume is case-sensitive"))
    func aShellFolderMatchesItsEntryWhateverEitherCaseIsSpelled() {
        let other = root.appendingPathComponent("REPO", isDirectory: true)
        checkouts(repo, answeringIn: repo)
        checkouts(repo, answeringIn: other)

        for (entryFolder, shellFolder) in [(repo, other), (other, repo)] {
            #expect(titles(holding: shellFolder, among: [entry("Repo", at: entryFolder)]) == ["Repo"])
        }
    }
}
