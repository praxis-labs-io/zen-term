import AppKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@MainActor
@Suite(.serialized, .leakChecked, ReducedMotion())
final class RepoPickerWorktreeChurnTests {
    private let git = FakeRunner.install()
    private let root = URL(fileURLWithPath: "/zenterm-wt-churn", isDirectory: true)
    private let sha = "9fceb02d0ae598e95dc970b74767f19372d61af8"

    init() {
        GitRepoStatus.resetForTesting()
    }

    isolated deinit {
        MachineCommand.runOverrideForTesting = nil
        GitRepoStatus.resetForTesting()
    }

    @Test func aWorktreeRow_showsItsOwnCounts_notItsParents() async throws {
        let repo = root.appendingPathComponent("work", isDirectory: true)
        let linked = root.appendingPathComponent("linked", isDirectory: true)
        git.repo(at: repo)
        git.repo(at: linked, branch: "side")
        git.reply(["git", "rev-parse", "--git-common-dir"], "\(repo.path)/.git", in: repo)
        git.reply(
            ["git", "worktree", "list", "--porcelain", "-z"],
            "worktree \(repo.path)\0HEAD \(sha)\0branch refs/heads/main\0\0"
                + "worktree \(linked.path)\0HEAD \(sha)\0branch refs/heads/side\0\0", in: repo)
        let status = ["git", "--no-optional-locks", "status", "--porcelain=v2", "--branch"]
        git.reply(status, "", in: repo)
        git.reply(status, "? untracked.txt", in: linked)

        let overlay = RepoPickerOverlay(
            entries: [Workspace(title: "work", path: repo, tabs: [], env: [:])],
            onChoose: { _, _ in }, onAddWorkspace: {}, onDismiss: {})

        for _ in 0..<2 {
            _ = overlay.control(NSTextField(), textView: NSTextView(), doCommandBy: #selector(NSResponder.moveDown(_:)))
        }
        await waitUntil("the closed worktree to be counted") {
            overlay.barHintsForTesting.contains { $0.label == "Show Worktrees" }
        }
        #expect(overlay.toggleFold(at: overlay.selected))

        await waitUntil("the worktree row to show its untracked file") {
            worktreeRow(in: overlay).map { counts(on: $0) == "?1" } ?? false
        }
        let parent = try #require(
            overlay.rowViews.compactMap { $0 as? WorkspacePickerRowView }
                .first { $0.worktree == nil })
        await waitUntil("the parent's counts to land") { GitRepoStatus.churn(repo, on: .thisMac) != nil }
        #expect(counts(on: parent) == "", "the untracked file is the worktree's, not the parent's")
    }

    private func worktreeRow(in overlay: RepoPickerOverlay) -> WorkspacePickerRowView? {
        overlay.rowViews.compactMap { $0 as? WorkspacePickerRowView }
            .first { $0.worktree?.branch == "side" }
    }

    private func counts(on row: NSView) -> String? {
        descendants(of: row).compactMap { $0 as? NSTextField }
            .first { $0.lineBreakMode == .byClipping }?.stringValue
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}
