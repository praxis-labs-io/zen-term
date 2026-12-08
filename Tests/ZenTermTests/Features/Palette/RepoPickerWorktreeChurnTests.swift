import AppKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class RepoPickerWorktreeChurnTests: WindowTestCase {
    private var root: URL!
    private var window: NSWindow?

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-wt-churn-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
    }

    override func tearDownWithError() throws {
        window = nil
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    func test_aWorktreeRow_showsItsOwnCounts_notItsParents() throws {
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
            entries: [
                Workspace(
                    title: "work", path: repo, tabs: [],
                    env: [:])
            ],
            onChoose: { _, _ in }, onAddWorkspace: {}, onDismiss: {})
        mount(overlay)

        waitUntil(
            worktreeRow(in: overlay).map { counts(on: $0) == "?1" } ?? false,
            "the worktree row to show its untracked file")
        let parent = try XCTUnwrap(
            overlay.rowViews.compactMap { $0 as? WorkspacePickerRowView }
                .first { $0.worktree == nil })
        waitUntil(
            GitRepoStatus.churn(repo, on: .thisMac) != nil, "the parent's counts to land")
        XCTAssertEqual(counts(on: parent), "", "the untracked file is the worktree's, not the parent's")
    }

    private let sha = "9fceb02d0ae598e95dc970b74767f19372d61af8"

    private func worktreeRow(in overlay: RepoPickerOverlay) -> WorkspacePickerRowView? {
        overlay.rowViews.compactMap { $0 as? WorkspacePickerRowView }
            .first { $0.worktree?.branch == "side" }
    }

    private func counts(on row: NSView) -> String? {
        descendants(of: row).compactMap { $0 as? NSTextField }
            .first { $0.lineBreakMode == .byClipping }?.stringValue
    }

    private func mount(_ overlay: PaletteOverlay) {
        overlay.translatesAutoresizingMaskIntoConstraints = true
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 500),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView?.addSubview(overlay)
        overlay.frame = NSRect(x: 0, y: 0, width: 560, height: 420)
        self.window = window
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}
