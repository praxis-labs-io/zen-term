import AppKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
@Suite(.serialized, .leakChecked, .reducedMotion, .fakeRunner, .scopedAppConfig)
final class RepoPickerWorktreeReadTests {
    private static let list = ["git", "worktree", "list", "--porcelain", "-z"]
    private static let damaged = GitCommand.Failure(status: 128, stderr: "fatal: bad config line 1")

    private let git = FakeRunnerScope.current
    private let root = URL(fileURLWithPath: "/zenterm-picker-reads", isDirectory: true)

    init() { GitRepoStatus.resetForTesting() }

    isolated deinit { GitRepoStatus.resetForTesting() }

    @Test func aFirstRead_saysItIsLoading_untilTheListingLandsUnderTheFold() async throws {
        reply(to: "alpha")
        reply(to: "beta", branches: "one", "two")
        let overlay = picker("alpha", "beta")
        let selected = overlay.selected
        #expect(try lead("beta", in: overlay).read == .loading)
        #expect(try lead("beta", in: overlay).accessibilityValue() as? String == "Reading worktrees")
        #expect(barLabels(of: overlay) == ["Open", "Actions"], "nothing to fold yet")

        await GitRepoStatus.settleProbesForTesting()

        #expect(try lead("beta", in: overlay).read == nil)
        #expect(
            try lead("beta", in: overlay).accessibilityValue() as? String
                == "on branch main, folded")
        #expect(titles(in: overlay) == ["alpha", "beta"])
        #expect(overlay.selected == selected)
    }

    @Test func aPlainFolder_showsNoFailure_andNoLoadingOnceGitHasAnswered() async throws {
        let plain = root.appendingPathComponent("plain", isDirectory: true)
        let overlay = picker(entries: [workspace("plain")])
        await GitRepoStatus.settleProbesForTesting()
        #expect(try lead("plain", in: overlay).read == nil)

        GitRepoStatus.resetForTesting()
        GitRepoStatus.refresh([plain], on: .thisMac) {}
        await GitRepoStatus.settleProbesForTesting()

        #expect(GitRepoStatus.worktrees(plain, on: .thisMac) == nil, "premise: no listing has landed")
        #expect(WorkspacePickerWorktrees(entries: [workspace("plain")]).reads.isEmpty)
    }

    @Test func aMacWithoutGit_showsNoFailure() async throws {
        GitCommand.forgetAvailabilityForTesting()
        git.reply(["xcode-select", "-p"], exitingWith: 2)
        git.repo(at: workspace("alpha").path)
        let overlay = picker("alpha")

        await GitRepoStatus.settleProbesForTesting()

        #expect(try lead("alpha", in: overlay).read == nil)
    }

    @Test func aFailedFirstRead_unfoldsToARowThatRetries_fromTheBarTabAndTheMenu() async throws {
        fail("alpha")
        let overlay = picker("alpha")
        await GitRepoStatus.settleProbesForTesting()

        #expect(
            try lead("alpha", in: overlay).accessibilityValue() as? String
                == "on branch main, Couldn't read worktrees, folded")
        #expect(titles(in: overlay) == ["alpha"])
        #expect(barLabels(of: overlay) == ["Open", "Show Worktrees", "Actions"])
        #expect(overlay.menuGroups(at: overlay.selected).first?.map(\.title).contains("Show Worktrees") == true)

        pressTab(on: overlay)
        #expect(titles(in: overlay) == ["alpha", "Couldn't read worktrees for alpha"])
        #expect(barLabels(of: overlay) == ["Open", "Hide Worktrees", "Actions"])

        moveDown(in: overlay)
        #expect(barLabels(of: overlay) == ["Retry", "Hide Worktrees"])
        #expect(overlay.barHintsForTesting.first?.keys == RowMenu.returnKey)
        #expect(overlay.createTarget?.workspace.title == "alpha")

        pressTab(on: overlay)
        #expect(titles(in: overlay) == ["alpha"])
        #expect(selectedTitle(in: overlay) == "alpha")
    }

    @Test func aFailedRead_keepsTheLastWorktrees_underTheFailure() async throws {
        reply(to: "alpha", branches: "one")
        let overlay = picker("alpha")
        await GitRepoStatus.settleProbesForTesting()
        fail("alpha")

        overlay.relistWorktrees()
        await GitRepoStatus.settleProbesForTesting()

        #expect(
            try lead("alpha", in: overlay).accessibilityValue() as? String
                == "on branch main, Couldn't read worktrees, folded")
        pressTab(on: overlay)
        #expect(titles(in: overlay) == ["alpha", "Couldn't read worktrees for alpha", "one"])
    }

    @Test func returnOnTheFailure_readsThatWorkspaceAlone_andFailsAgainInPlace() async throws {
        let overlay = try await pickerOnAFailure("alpha", "beta")
        let before = git.ran.count
        let row = try unreadRow(in: overlay)

        pressReturn(on: overlay)
        pressReturn(on: overlay)

        #expect(selectedTitle(in: overlay) == "Reading worktrees for alpha…")
        #expect(row.content.leading == .spinner)
        #expect(barLabels(of: overlay) == ["Hide Worktrees"])
        await GitRepoStatus.settleProbesForTesting()

        let listed = git.ran.dropFirst(before).filter { $0.argv == Self.list }
        #expect(listed.map { $0.folder?.lastPathComponent } == ["alpha"])
        #expect(selectedTitle(in: overlay) == "Couldn't read worktrees for alpha")
        #expect(barLabels(of: overlay) == ["Retry", "Hide Worktrees"])
    }

    @Test func aFailureWithNoWorktrees_unfoldsFromAClick() async throws {
        fail("alpha")
        let overlay = picker("alpha")
        await GitRepoStatus.settleProbesForTesting()

        let control = try #require(views(in: try lead("alpha", in: overlay)).lazy.compactMap { $0 as? AppButton }.first)
        #expect(!control.isHiddenOrHasHiddenAncestor, "the chip alone takes no click")
        #expect(control.accessibilityLabel() == "Show Worktrees")
        control.onTap()

        #expect(titles(in: overlay) == ["alpha", "Couldn't read worktrees for alpha"])
    }

    @Test func aRetry_readsTheRepoRootThatFailedWithTheWorktrees() async throws {
        let repo = workspace("alpha").path.standardizedFileURL
        fail("alpha")
        git.fail(FakeRunner.factsArgv, in: repo, with: Self.damaged)
        let overlay = picker("alpha")
        await GitRepoStatus.settleProbesForTesting()
        pressTab(on: overlay)
        moveDown(in: overlay)
        #expect(GitRepoStatus.repoRoot(repo, on: .thisMac) == nil, "premise: the outage hid the repo root too")
        git.reply(FakeRunner.factsArgv, "\(repo.path)/.git\n\n\(repo.path)\n0000000\nmain", in: repo)
        reply(to: "alpha", branches: "one")

        pressReturn(on: overlay)
        await GitRepoStatus.settleProbesForTesting()

        #expect(titles(in: overlay) == ["alpha", "one"])
        #expect(GitRepoStatus.repoRoot(repo, on: .thisMac)?.path == repo.path)
    }

    @Test func aRetryThatFindsNoWorktrees_selectsTheWorkspace() async throws {
        let overlay = try await pickerOnAFailure("alpha", "beta")
        reply(to: "alpha")

        pressReturn(on: overlay)
        await GitRepoStatus.settleProbesForTesting()

        #expect(titles(in: overlay) == ["alpha", "beta"])
        #expect(selectedTitle(in: overlay) == "alpha")
        #expect(try lead("alpha", in: overlay).read == nil)
        #expect(barLabels(of: overlay) == ["Open", "Actions"])
    }

    @Test func aRetryThatFindsWorktrees_listsThemInTheFailuresPlace() async throws {
        let overlay = try await pickerOnAFailure("alpha", "beta")
        reply(to: "alpha", branches: "one", "two")

        pressReturn(on: overlay)
        await GitRepoStatus.settleProbesForTesting()

        #expect(titles(in: overlay) == ["alpha", "one", "two", "beta"])
        #expect(selectedTitle(in: overlay) == "one")
    }

    @Test func aFailedFirstRead_isLoadingAgainInTheNextPicker() async throws {
        fail("alpha")
        let first = picker("alpha")
        await GitRepoStatus.settleProbesForTesting()
        #expect(try lead("alpha", in: first).read == .failed("Bad config line 1."))
        reply(to: "alpha", branches: "one")

        let second = picker("alpha")
        #expect(try lead("alpha", in: second).read == .loading)
        await GitRepoStatus.settleProbesForTesting()

        #expect(barLabels(of: second) == ["Open", "Show Worktrees", "Actions"])
        #expect(try lead("alpha", in: second).read == nil)
    }

    @Test func aClearedSearch_goesBackToNewWorkspace() async throws {
        fail("alpha")
        reply(to: "beta")
        let overlay = picker(
            entries: [workspace("alpha"), workspace("beta")],
            open: [
                RunningWorkspace(
                    window: 1, id: WorkspaceID(raw: 1), name: "alpha", folder: workspace("alpha").path,
                    isWorktree: false, removedWorktreeName: nil)
            ])
        await GitRepoStatus.settleProbesForTesting()
        _ = overlay.toggleFold(at: try index(of: "alpha", in: overlay))
        #expect(titles(in: overlay) == ["alpha", "Couldn't read worktrees for alpha", "beta"])

        type("beta", into: overlay)
        type("", into: overlay)

        #expect(titles(in: overlay) == ["alpha", "Couldn't read worktrees for alpha", "beta"])
        #expect(selectedTitle(in: overlay) == "New Workspace")
    }

    private func pickerOnAFailure(_ names: String...) async throws -> RepoPickerOverlay {
        for name in names.dropFirst() { reply(to: name) }
        fail(names[0])
        let overlay = picker(entries: names.map(workspace))
        await GitRepoStatus.settleProbesForTesting()
        pressTab(on: overlay)
        moveDown(in: overlay)
        try #require(selectedTitle(in: overlay) == "Couldn't read worktrees for \(names[0])")
        return overlay
    }

    private func picker(_ names: String...) -> RepoPickerOverlay { picker(entries: names.map(workspace)) }

    private func picker(entries: [Workspace], open: [RunningWorkspace] = []) -> RepoPickerOverlay {
        let overlay = RepoPickerOverlay(
            entries: entries, open: open, current: open.first?.id, onChoose: { _, _ in }, onAddWorkspace: {},
            onDismiss: {})
        overlay.translatesAutoresizingMaskIntoConstraints = true
        overlay.frame = NSRect(x: 0, y: 0, width: 560, height: 420)
        stepOntoAWorkspace(overlay)
        return overlay
    }

    private func stepOntoAWorkspace(_ overlay: RepoPickerOverlay) {
        let rows = overlay.rowViews.map { $0 as? WorkspacePickerRowView }
        let others = rows.indices.filter { rows[$0].map { $0.state != .current } ?? false }
        guard let target = others.first(where: { rows[$0]?.state != nil }) ?? others.first else { return }
        while overlay.selected != target {
            _ = overlay.control(NSTextField(), textView: NSTextView(), doCommandBy: #selector(NSResponder.moveDown(_:)))
        }
    }

    private func workspace(_ name: String) -> Workspace {
        Workspace(title: name, path: root.appendingPathComponent(name, isDirectory: true), tabs: [], env: [:])
    }

    private func fail(_ name: String) {
        git.repo(at: workspace(name).path)
        git.fail(Self.list, in: workspace(name).path, with: Self.damaged)
    }

    private func reply(to name: String, branches: String...) {
        let repo = workspace(name).path
        let sha = String(repeating: "0", count: 40)
        let trees = [(repo.path, "main")] + branches.map { ("\(root.path)/trees/\(name)/\($0)", $0) }
        git.repo(at: repo)
        git.reply(["git", "rev-parse", "--git-common-dir"], "\(repo.path)/.git", in: repo)
        git.reply(
            Self.list, trees.map { "worktree \($0)\0HEAD \(sha)\0branch refs/heads/\($1)\0\0" }.joined(), in: repo)
    }

    private func titles(in overlay: RepoPickerOverlay) -> [String] {
        overlay.rowViews.filter { !($0 is WorkspacePickerActionRowView) }.compactMap { ($0 as? ListRow)?.title }
    }

    private func barLabels(of overlay: RepoPickerOverlay) -> [String] { overlay.barHintsForTesting.map(\.label) }

    private func selectedTitle(in overlay: RepoPickerOverlay) -> String? {
        (overlay.rowViews[overlay.selected] as? ListRow)?.title
    }

    private func index(of title: String, in overlay: RepoPickerOverlay) throws -> Int {
        try #require(overlay.rowViews.firstIndex { ($0 as? ListRow)?.title == title })
    }

    private func lead(_ title: String, in overlay: RepoPickerOverlay) throws -> WorkspacePickerRowView {
        try #require(overlay.rowViews[try index(of: title, in: overlay)] as? WorkspacePickerRowView)
    }

    private func unreadRow(in overlay: RepoPickerOverlay) throws -> WorkspacePickerUnreadRowView {
        try #require(overlay.rowViews.lazy.compactMap { $0 as? WorkspacePickerUnreadRowView }.first)
    }

    private func views(in view: NSView) -> [NSView] { view.subviews.flatMap { [$0] + views(in: $0) } }

    private func type(_ query: String, into overlay: RepoPickerOverlay) {
        let field = views(in: overlay).lazy.compactMap { $0 as? NSTextField }.first { $0.delegate is PaletteOverlay }
        field?.stringValue = query
        overlay.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
    }

    private func pressTab(on overlay: RepoPickerOverlay) { send(#selector(NSResponder.insertTab(_:)), to: overlay) }

    private func moveDown(in overlay: RepoPickerOverlay) { send(#selector(NSResponder.moveDown(_:)), to: overlay) }

    private func pressReturn(on overlay: RepoPickerOverlay) {
        send(#selector(NSResponder.insertNewline(_:)), to: overlay)
    }

    private func send(_ selector: Selector, to overlay: RepoPickerOverlay) {
        _ = overlay.control(NSTextField(), textView: NSTextView(), doCommandBy: selector)
    }
}
