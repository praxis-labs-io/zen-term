import AppKit
import TerminalKit
import Testing
import WorktreeKit
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@MainActor
@Suite(.serialized, .leakChecked, .reducedMotion, .fakeRunner, .scopedAppConfig)
final class RepoPickerWorktreeRowTests {
    private let git = FakeRunnerScope.current
    private let originalKeymap = GeneralConfig.current
    private let scratch = FileManager.default.temporaryDirectory
        .appendingPathComponent("zenterm-picker-rows-\(UUID().uuidString)", isDirectory: true)
    private let worktreeRoot: URL
    private let repoRoot: URL

    init() {
        worktreeRoot = scratch.appendingPathComponent("worktrees", isDirectory: true).standardizedFileURL
        repoRoot = scratch.appendingPathComponent("repos", isDirectory: true).standardizedFileURL
        WorktreeStore.rootOverrideForTesting = worktreeRoot
        GitRepoStatus.resetForTesting()
    }

    isolated deinit {
        WorktreeStore.rootOverrideForTesting = nil
        GitRepoStatus.resetForTesting()
        try? FileManager.default.removeItem(at: scratch)
    }

    @Test func theList_isOpenHere_thenOtherWindows_thenClosedInConfigOrder() {
        let overlay = makeRepoPicker(
            entries: [
                workspace("gamma", path: path("gamma")), workspace("alpha", path: path("alpha")),
                workspace("beta", path: path("beta")), workspace("delta", path: path("delta")),
            ],
            open: [running(window: 1, name: "alpha", folder: path("alpha"), isWorktree: false)],
            elsewhere: [running(window: 2, name: "beta", folder: path("beta"), isWorktree: false)])
        mount(overlay)
        overlay.stepOntoAWorkspace()

        #expect(
            listed(in: overlay) == ["open:alpha", "open:beta", "workspace:gamma", "workspace:delta"],
            "closed workspaces keep the config's order rather than the alphabet's")
        #expect(shape(of: overlay).prefix(4) == ["# New", "new", "add", "# Workspaces"])
        #expect(
            overlay.rowViews.compactMap { ($0 as? WorkspacePickerRowView)?.state } == [.open, .otherWindow],
            "open rows know where they are open, for VoiceOver and the icon")
        #expect(shownStateWords(in: overlay) == [], "Current is the only state word a row shows")
    }

    @Test func aListingThatMovesNoRow_stillNamesTheSelectedWorktreesActions() {
        let repo = path("alpha")
        let tree = worktree(repo, "one")
        let overlay = makeRepoPicker(
            entries: [workspace("alpha", path: repo)],
            open: [
                running(window: 1, name: "alpha", folder: repo, isWorktree: false),
                running(window: 1, name: "alpha: one", folder: tree.path),
            ],
            current: WorkspaceID(raw: 7))
        mount(overlay)
        overlay.stepOntoAWorkspace()
        _ = overlay.control(NSTextField(), textView: NSTextView(), doCommandBy: #selector(NSResponder.moveDown(_:)))
        let before = shape(of: overlay)
        let views = overlay.rowViews
        #expect(before[overlay.selected] == "open:alpha: one")
        #expect(menu(of: overlay) == [["Switch"]])

        overlay.setWorktrees(listing(repo, "one"), for: repo)

        #expect(shape(of: overlay) == before, "the open worktree is the only one, so no row moves")
        #expect(overlay.rowViews.map(ObjectIdentifier.init) == views.map(ObjectIdentifier.init))
        #expect(
            menu(of: overlay) == [["Switch", "New Worktree…"], ["Remove Worktree…"]],
            "the listing is what makes the selected row a removable worktree")
    }

    @Test func aClosedParentOpenInAnotherWindow_isALabel_notASecondCopy() throws {
        let repo = path("alpha")
        let tree = worktree(repo, "one")
        let overlay = makeRepoPicker(
            entries: [workspace("alpha", path: repo)],
            open: [running(window: 1, name: "alpha", folder: repo, isWorktree: false)],
            elsewhere: [
                RunningWorkspace(
                    window: 2, id: nil, name: "alpha", folder: repo, isWorktree: false, removedWorktreeName: nil),
                running(window: 2, name: "alpha: one", folder: tree.path),
            ])
        mount(overlay)
        overlay.stepOntoAWorkspace()

        #expect(listed(in: overlay) == ["open:alpha", "ghost:alpha", "open:alpha: one"])
        #expect(
            !overlay.isSelectable(at: try row("ghost:alpha", in: overlay)),
            "alpha is already listed open, so its label is not a stop")
    }

    @Test func thePickerOpensOnNewWorkspace_whateverIsOpen() {
        let overlay = makeRepoPicker(
            entries: [workspace("alpha", path: path("alpha")), workspace("beta", path: path("beta"))],
            open: [running(window: 2, name: "beta", folder: path("beta"), isWorktree: false)],
            current: WorkspaceID(raw: 1))
        mount(overlay)

        #expect(shape(of: overlay)[overlay.selected] == "new")
    }

    @Test func aClosedParent_isFoundByTheTitleItShows_afterAConfigRename() {
        let repo = path("alpha")
        let tree = worktree(repo, "one")
        let overlay = makeRepoPicker(
            entries: [workspace("Renamed", path: repo)],
            open: [
                RunningWorkspace(
                    window: 1, id: nil, name: "alpha", folder: repo, isWorktree: false, removedWorktreeName: nil),
                running(window: 1, name: "alpha: one", folder: tree.path),
            ])
        mount(overlay)
        overlay.stepOntoAWorkspace()

        type("Renamed", into: overlay)

        #expect(listed(in: overlay) == ["workspace:Renamed", "open:alpha: one"])
    }

    @Test func newWorktree_readsItsShortcutFromTheLiveKeymap() {
        setKeymap([KeyChord(command: true, shift: true, key: "n"): .command(.createWorktree)])
        let overlay = makeRepoPicker(entries: [workspace("alpha")])
        mount(overlay)
        overlay.stepOntoAWorkspace()

        #expect(menuKeys(of: overlay) == ["Open": "⏎", "New Worktree…": "⌘⇧N"])
    }

    @Test func withTheWorktreeActionsUnbound_theirItemsShowNoShortcut() throws {
        setKeymap([:])
        let repo = path("alpha")
        let overlay = makeRepoPicker(entries: [workspace("alpha", path: repo)])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "one"), for: repo)
        toggleFold("workspace:alpha", in: overlay)
        send(#selector(NSResponder.moveDown(_:)), to: overlay)

        #expect(menu(of: overlay) == [["Open", "New Worktree…"], ["Remove Worktree…"]])
        #expect(menuKeys(of: overlay) == ["Open": "⏎"])
    }

    @Test func theCreateTarget_isNilOnTheActionRows() {
        let overlay = makeRepoPicker(entries: [workspace("alpha")])
        mount(overlay)
        overlay.stepOntoAWorkspace()

        #expect(shape(of: overlay)[overlay.selected] == "workspace:alpha")
        #expect(overlay.createTarget != nil)

        send(#selector(NSResponder.moveUp(_:)), to: overlay)

        #expect(shape(of: overlay)[overlay.selected] == "add")
        #expect(overlay.createTarget == nil)

        type("zz", into: overlay)

        #expect(shape(of: overlay)[overlay.selected] == "new")
        #expect(overlay.createTarget == nil)
    }

    @Test func onAWorkspaceRow_theTargetIsThatWorkspaceAndItsOwnCheckout() throws {
        let repo = path("alpha")
        let overlay = makeRepoPicker(entries: [workspace("alpha", path: repo)])
        mount(overlay)
        overlay.stepOntoAWorkspace()

        let target = try #require(overlay.createTarget)

        #expect(target.workspace.title == "alpha")
        #expect(target.repo == repo)
    }

    @Test func aListingSeenBefore_showsItsWorktreesBeforeTheNextProbeAnswers() {
        let repo = path("alpha")
        GitRepoStatus.setWorktreesForTesting(listing(repo, "one", "two"), for: repo)

        let overlay = makeRepoPicker(entries: [workspace("alpha", path: repo)])
        toggleFold("workspace:alpha", in: overlay)

        #expect(
            shape(of: overlay).filter { $0.hasPrefix("worktree:") } == ["worktree:one", "worktree:two"],
            "a reopened picker must not wait on git to list what it already knows")
    }

    @Test func onAWorktreeRow_theBranchIsCutFromTheWorktreeAndCarryComesFromTheParent() throws {
        let repo = path("alpha")
        let parent = workspace("alpha", path: repo)
        let overlay = makeRepoPicker(entries: [parent])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "feature/zen-455"), for: repo)
        toggleFold("workspace:alpha", in: overlay)
        send(#selector(NSResponder.moveDown(_:)), to: overlay)

        #expect(shape(of: overlay)[overlay.selected] == "worktree:feature/zen-455")
        let target = try #require(overlay.createTarget)
        #expect(target.workspace.path == repo, "carry comes from the parent checkout")
        #expect(target.repo == worktree(repo, "feature/zen-455").path, "the base is the row")
    }

    @Test func worktrees_renderUnderTheirWorkspaceInListingOrder() {
        let repo = path("alpha")
        let overlay = makeRepoPicker(entries: [workspace("alpha", path: repo), workspace("beta")])
        mount(overlay)
        overlay.stepOntoAWorkspace()

        overlay.setWorktrees(listing(repo, "one", "two"), for: repo)
        toggleFold("workspace:alpha", in: overlay)

        #expect(listed(in: overlay) == ["workspace:alpha", "worktree:one", "worktree:two", "workspace:beta"])
    }

    @Test func worktreeRow_isTitledByItsBranch_andDoesNotRepeatItAtTheRight() throws {
        let repo = path("alpha")
        let overlay = makeRepoPicker(entries: [workspace("alpha", path: repo)])
        mount(overlay)
        overlay.stepOntoAWorkspace()

        overlay.setWorktrees(listing(repo, "feature/zen-455"), for: repo)
        toggleFold("workspace:alpha", in: overlay)

        let row = try worktreeRow(in: overlay)
        #expect(row.title == "feature/zen-455")
        #expect(rightColumn(of: row) == nil)
    }

    @Test func everyRow_leadsWithALucideChip_mutedUntilItIsOpen() throws {
        let repo = path("alpha")
        let overlay = makeRepoPicker(entries: [workspace("alpha", path: repo)])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "alp-one"), for: repo)
        type("alp", into: overlay)
        overlay.layoutSubtreeIfNeeded()

        let rows = overlay.rowViews.compactMap { $0 as? ListRow }
        #expect(
            rows.map(\.content.leading) == [
                .process(.newWorkspace), .process(.closedWorkspace), .process(.closedWorktree),
            ], "an action leads in the Workspaces tint, and a row nothing has opened leads muted")
        for row in rows {
            let badge = try #require(row.processBadgeForTesting, "\(row.title) leads with no chip")
            #expect(badge.process.image != nil, "\(row.title)'s Lucide mark is not in the bundle")
        }
    }

    @Test func aRowsChip_isInTheWorkspacesTintOnlyWhileOpen() {
        typealias Style = WorkspacePickerRowView.Style
        #expect(Style.workspace.icon(isOpen: true) == .workspace)
        #expect(Style.workspace.icon(isOpen: false) == .closedWorkspace)
        #expect(Style.openChild.icon(isOpen: true) == .workspaceWorktree)
        #expect(Style.closedChild.icon(isOpen: false) == .closedWorktree)
        #expect(Style.ghost.icon(isOpen: false) == .closedWorkspace)
    }

    @Test func anOpenWorktreeRow_showsNoStateWord_andKeepsItsBranch() throws {
        let repo = path("alpha")
        let tree = worktree(repo, "one")
        let overlay = makeRepoPicker(
            entries: [workspace("alpha", path: repo)], openState: { $0 == tree.path ? .here : .closed })
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "one"), for: repo)
        toggleFold("workspace:alpha", in: overlay)

        let row = try worktreeRow(in: overlay)
        #expect(row.state == .open)
        #expect(row.content.titleSuffix == nil)
        #expect(row.title == "one")
    }

    @Test func aWorktreeRow_announcesThatItIsAWorktree_notJustItsBranch() throws {
        let repo = path("alpha")
        let overlay = makeRepoPicker(entries: [workspace("alpha", path: repo)])
        mount(overlay)
        overlay.stepOntoAWorkspace()

        overlay.setWorktrees(listing(repo, "one"), for: repo)
        toggleFold("workspace:alpha", in: overlay)

        let child = try worktreeRow(in: overlay)
        #expect(child.accessibilityLabel() == "one")
        #expect(child.accessibilityValue() as? String == "worktree on branch one")
    }

    @Test func detachedWorktree_isTitledByItsShortHead() throws {
        let repo = path("alpha")
        let overlay = makeRepoPicker(entries: [workspace("alpha", path: repo)])
        mount(overlay)
        overlay.stepOntoAWorkspace()

        let detached = Worktree(
            path: worktreeRoot.appendingPathComponent("alpha/loose", isDirectory: true), branch: nil,
            head: "abc1234def5678901234567890abcdef12345678", isLocked: false)
        overlay.setWorktrees(WorktreeListing(commonDir: repo, worktrees: [detached]), for: repo)
        toggleFold("workspace:alpha", in: overlay)

        let row = try worktreeRow(in: overlay)
        #expect(row.title == "abc1234")
    }

    @Test func detachedWorktree_opensATabNamedByItsHeadNotItsFolder() throws {
        let repo = path("alpha")
        var chosen: Workspace?
        let overlay = makeRepoPicker(
            entries: [workspace("alpha", path: repo)], onChoose: { ws, _ in chosen = ws })
        mount(overlay)
        overlay.stepOntoAWorkspace()
        let detached = Worktree(
            path: worktreeRoot.appendingPathComponent("alpha/runbook-detached", isDirectory: true),
            branch: nil, head: "abc1234def5678901234567890abcdef12345678", isLocked: false)
        overlay.setWorktrees(WorktreeListing(commonDir: repo, worktrees: [detached]), for: repo)
        toggleFold("workspace:alpha", in: overlay)

        overlay.activate(index: try row("worktree:abc1234", in: overlay), modifiers: [])

        #expect(chosen?.title == "alpha: abc1234")
    }

    @Test func aMachinesNewWorkspaceRow_opensOnItsMachineByID_soARenameWhileOpenStillReachesIt() throws {
        var opened: [String?] = []
        let overlay = RepoPickerOverlay(
            entries: [], onChoose: { _, _ in }, onAddWorkspace: {},
            machines: [TerminalKit.Machine(id: "id-air", name: "air", state: .connected)],
            onOpenOnMachine: { machine, _ in opened.append(machine) }, onDismiss: {})
        mount(overlay)
        overlay.stepOntoAWorkspace()
        let row = try #require(
            (0..<overlay.numberOfRows()).first { overlay.rowIdentity(at: $0) == ["new on", "air", ""] as AnyHashable })

        overlay.activate(index: row, modifiers: [])

        #expect(opened == ["id-air"])
    }

    private func label(in row: NSView, saying text: String) -> NSTextField? {
        descendants(of: row).compactMap { $0 as? NSTextField }.first { $0.stringValue == text }
    }

    @Test func worktreeRows_haveTheirOwnIdentityPerPath() {
        let repo = path("alpha")
        let overlay = makeRepoPicker(entries: [workspace("alpha", path: repo)])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "one", "two"), for: repo)
        toggleFold("workspace:alpha", in: overlay)

        let ids = (0..<overlay.numberOfRows()).map { overlay.rowIdentity(at: $0) }
        #expect(Set(ids.compactMap { $0 }).count == ids.count, "every row needs a distinct identity")
    }

    @Test func worktreeRow_isReusedAcrossARefilter() throws {
        let repo = path("alpha")
        let overlay = makeRepoPicker(entries: [workspace("alpha", path: repo), workspace("beta")])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "one"), for: repo)
        toggleFold("workspace:alpha", in: overlay)
        let before = try worktreeRow(in: overlay)

        type("one", into: overlay)

        #expect(listed(in: overlay) == ["workspace:alpha", "worktree:one"])
        #expect(try worktreeRow(in: overlay) === before, "the same worktree row, not a rebuild")
    }

    @Test func filter_matchingAWorktreeKeepsItsWorkspaceRow() {
        let repo = path("alpha")
        let overlay = makeRepoPicker(entries: [workspace("alpha", path: repo), workspace("beta")])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "hotfix"), for: repo)

        type("hotfix", into: overlay)

        #expect(
            listed(in: overlay) == ["workspace:alpha", "worktree:hotfix"],
            "a worktree row must never render orphaned")
    }

    @Test func filter_matchingOnlyAWorkspaceLeavesItFolded_untilTabShowsAllItsWorktrees() {
        let repo = path("alpha")
        let overlay = makeRepoPicker(entries: [workspace("alpha", path: repo), workspace("beta")])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "one", "two"), for: repo)

        type("alph", into: overlay)
        #expect(listed(in: overlay) == ["workspace:alpha"])
        #expect(barFold(in: overlay) == "Show Worktrees")

        pressTab(on: overlay)

        #expect(listed(in: overlay) == ["workspace:alpha", "worktree:one", "worktree:two"])
        #expect(shape(of: overlay)[overlay.selected] == "workspace:alpha")
    }

    @Test func return_onAWorktreeOpensTheParentRecipeAtItsPath() throws {
        let repo = path("alpha")
        var chosen: Workspace?
        let parent = Workspace(
            title: "alpha", path: repo, tabs: [Workspace.Tab(main: "nvim", right: "claude", bottom: "shell")],
            focus: Workspace.LaunchFocus(tab: 0, region: .right), env: ["A": "1"], carry: [".env"])
        let overlay = makeRepoPicker(entries: [parent], onChoose: { ws, _ in chosen = ws })
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "feature"), for: repo)
        toggleFold("workspace:alpha", in: overlay)

        overlay.activate(index: try row("worktree:feature", in: overlay), modifiers: [])

        #expect(chosen?.title == "alpha: feature")
        #expect(chosen?.path.lastPathComponent == "feature")
        #expect(chosen?.tabs[0].main == "nvim")
        #expect(chosen?.tabs[0].right == "claude")
        #expect(chosen?.tabs[0].bottom == "shell")
        #expect(chosen?.focus == Workspace.LaunchFocus(tab: 0, region: .right))
        #expect(chosen?.env == ["A": "1"])
        #expect(chosen?.carry == [".env"])
    }

    @Test func twoWorkspacesOfOneRepo_showTheWorktreesOnce() {
        let main = path("alpha")
        let inside = path("alpha-worktree")
        let shared = main.appendingPathComponent(".git")
        let overlay = makeRepoPicker(
            entries: [workspace("alpha", path: main), workspace("alpha wt", path: inside)])
        mount(overlay)
        overlay.stepOntoAWorkspace()

        let trees = [worktree(main, "one")]
        overlay.setWorktrees(WorktreeListing(commonDir: shared, worktrees: trees), for: main)
        overlay.setWorktrees(WorktreeListing(commonDir: shared, worktrees: trees), for: inside)
        toggleFold("workspace:alpha", in: overlay)

        #expect(listed(in: overlay) == ["workspace:alpha", "worktree:one", "workspace:alpha wt"])
    }

    @Test func twoRepos_eachKeepTheirOwnWorktrees() {
        let alpha = path("alpha")
        let beta = path("beta")
        let overlay = makeRepoPicker(
            entries: [workspace("alpha", path: alpha), workspace("beta", path: beta)])
        mount(overlay)
        overlay.stepOntoAWorkspace()

        overlay.setWorktrees(listing(alpha, "one"), for: alpha)
        overlay.setWorktrees(listing(beta, "two"), for: beta)
        toggleFold("workspace:alpha", in: overlay)
        toggleFold("workspace:beta", in: overlay)

        #expect(listed(in: overlay) == ["workspace:alpha", "worktree:one", "workspace:beta", "worktree:two"])
    }

    @Test func aWorktreeThatIsAlreadyAWorkspace_isNotRepeated() {
        let repo = path("alpha")
        let tree = worktree(repo, "one")
        let overlay = makeRepoPicker(
            entries: [workspace("alpha", path: repo), workspace("one", path: tree.path)])
        mount(overlay)
        overlay.stepOntoAWorkspace()

        overlay.setWorktrees(WorktreeListing(commonDir: repo, worktrees: [tree]), for: repo)

        #expect(listed(in: overlay) == ["workspace:alpha", "workspace:one"])
    }

    @Test func aWorkspaceThatListsNothing_doesNotClaimTheGroup() {
        let docs = path("repo-docs")
        let repo = path("repo")
        let shared = repo.appendingPathComponent(".git")
        let overlay = makeRepoPicker(
            entries: [workspace("Docs", path: docs), workspace("Repo", path: repo)])
        mount(overlay)
        overlay.stepOntoAWorkspace()

        overlay.setWorktrees(WorktreeListing(commonDir: shared, worktrees: []), for: docs)
        overlay.setWorktrees(
            WorktreeListing(commonDir: shared, worktrees: [worktree(repo, "one")]), for: repo)
        toggleFold("workspace:Repo", in: overlay)

        #expect(listed(in: overlay) == ["workspace:Docs", "workspace:Repo", "worktree:one"])
    }

    @Test func ownership_doesNotMoveWhenAFilterReordersTheList() throws {
        let owner = path("owner")
        let other = path("other")
        let shared = owner.appendingPathComponent(".git")
        var chosen: Workspace?
        let ownerWorkspace = Workspace(
            title: "b-x", path: owner, tabs: [Workspace.Tab(main: "nvim")], env: [:])
        let overlay = makeRepoPicker(
            entries: [ownerWorkspace, workspace("a-x", path: other)],
            onChoose: { ws, _ in chosen = ws })
        mount(overlay)
        overlay.stepOntoAWorkspace()
        let trees = [worktree(owner, "shared-branch")]
        overlay.setWorktrees(WorktreeListing(commonDir: shared, worktrees: trees), for: owner)
        overlay.setWorktrees(WorktreeListing(commonDir: shared, worktrees: trees), for: other)
        toggleFold("workspace:b-x", in: overlay)
        #expect(listed(in: overlay) == ["workspace:b-x", "worktree:shared-branch", "workspace:a-x"])

        type("x", into: overlay)
        toggleFold("workspace:b-x", in: overlay)

        #expect(
            listed(in: overlay) == ["workspace:a-x", "workspace:b-x", "worktree:shared-branch"],
            "the filter reorders the workspaces, and the worktree stays with b-x")
        let index = try #require(shape(of: overlay).firstIndex(of: "worktree:shared-branch"))
        overlay.activate(index: index, modifiers: [])
        #expect(chosen?.tabs[0].main == "nvim", "b-x's recipe, not a-x's")
    }

    @Test func filter_findsADetachedWorktreeByItsShortHead() {
        let repo = path("alpha")
        let overlay = makeRepoPicker(
            entries: [workspace("alpha", path: repo), workspace("beta")])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        let detached = Worktree(
            path: worktreeRoot.appendingPathComponent("alpha/loose", isDirectory: true), branch: nil,
            head: "abc1234def5678901234567890abcdef12345678", isLocked: false)
        overlay.setWorktrees(WorktreeListing(commonDir: repo, worktrees: [detached]), for: repo)

        type("abc1234", into: overlay)

        #expect(listed(in: overlay) == ["workspace:alpha", "worktree:abc1234"])
    }

    @Test func accessibility_doesNotCallADetachedHeadABranch() {
        func description(_ head: String, branch: String?) -> String {
            let tree = Worktree(path: worktreeRoot, branch: branch, head: "abc1234", isLocked: false)
            return WorkspacePickerRowView.headDescription(head, tree, isWorktree: true)
        }
        #expect(WorkspacePickerRowView.headDescription("main", nil, isWorktree: false) == "on branch main")
        #expect(WorkspacePickerRowView.headDescription("abc1234", nil, isWorktree: true) == "worktree at abc1234")
        #expect(description("feature", branch: "feature") == "worktree on branch feature")
        #expect(description("abc1234", branch: nil) == "worktree with a detached head at abc1234")
    }

    @Test func rowsArrivingAfterTheCard_keepTheSelection() {
        let repo = path("alpha")
        let overlay = makeRepoPicker(
            entries: [workspace("alpha", path: repo), workspace("beta")])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        send(#selector(NSResponder.moveDown(_:)), to: overlay)
        #expect(shape(of: overlay)[overlay.selected] == "workspace:beta")

        overlay.setWorktrees(listing(repo, "one", "two"), for: repo)

        #expect(shape(of: overlay)[overlay.selected] == "workspace:beta")
    }

    @Test func theSelectedWorktree_isNilOnTheAddRow() {
        let overlay = makeRepoPicker(entries: [workspace("alpha")])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        send(#selector(NSResponder.moveUp(_:)), to: overlay)

        #expect(shape(of: overlay)[overlay.selected] == "add")
        #expect(overlay.selectedWorktree == nil)
    }

    @Test func theSelectedWorktree_isNilOnAWorkspaceRow() {
        let repo = path("alpha")
        let overlay = makeRepoPicker(entries: [workspace("alpha", path: repo)])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "one"), for: repo)

        #expect(shape(of: overlay)[overlay.selected] == "workspace:alpha")
        #expect(overlay.selectedWorktree == nil)
    }

    @Test func onAWorktreeRow_itNamesTheWorktreeAndItsParent() throws {
        let repo = path("alpha")
        let overlay = makeRepoPicker(entries: [workspace("alpha", path: repo)])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "one", "two"), for: repo)
        toggleFold("workspace:alpha", in: overlay)
        send(#selector(NSResponder.moveDown(_:)), to: overlay)

        let selection = try #require(overlay.selectedWorktree)
        #expect(selection.worktree.branch == "one")
        #expect(selection.parent.title == "alpha")
    }

    @Test func removeWorktree_isInAClosedWorktreesMenu_inTheDestructiveColor_withItsShortcut() {
        setKeymap([KeyChord(option: true, key: "backspace"): .command(.removeWorktree)])
        let repo = path("alpha")
        let overlay = makeRepoPicker(entries: [workspace("alpha", path: repo)])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "one"), for: repo)
        toggleFold("workspace:alpha", in: overlay)
        #expect(menu(of: overlay) == [["Open", "Hide Worktrees", "New Worktree…"], ["Edit Workspace…"]])

        send(#selector(NSResponder.moveDown(_:)), to: overlay)

        #expect(shape(of: overlay)[overlay.selected] == "worktree:one")
        #expect(overlay.menuTitle(at: overlay.selected) == "one")
        #expect(menu(of: overlay) == [["Open", "New Worktree…"], ["Remove Worktree…"]])
        #expect(menuKeys(of: overlay) == ["Open": "⏎", "Remove Worktree…": "⌥⌫"])
        #expect(
            overlay.menuGroups(at: overlay.selected).joined().filter { RowMenu.content($0).isDestructive }.map(\.title)
                == ["Remove Worktree…"])
        #expect(overlay.barHintsForTesting.map(\.label) == ["Open", "Hide Worktrees", "Actions"])
    }

    @Test func aClosedWorkspace_listsOpenTheFoldAndNewWorktree_andTheNewRowsHaveNoActions() {
        let repo = path("alpha")
        let overlay = makeRepoPicker(entries: [workspace("alpha", path: repo)])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        #expect(menu(of: overlay) == [["Open", "New Worktree…"], ["Edit Workspace…"]])
        #expect(overlay.barHintsForTesting.map(\.label) == ["Open", "Actions"])

        overlay.setWorktrees(listing(repo, "one"), for: repo)

        #expect(overlay.menuTitle(at: overlay.selected) == "alpha")
        #expect(menu(of: overlay) == [["Open", "Show Worktrees", "New Worktree…"], ["Edit Workspace…"]])
        #expect(menuKeys(of: overlay)["Show Worktrees"] == "⇥")
        #expect(overlay.barHintsForTesting.map(\.label) == ["Open", "Show Worktrees", "Actions"])

        send(#selector(NSResponder.moveUp(_:)), to: overlay)
        #expect(shape(of: overlay)[overlay.selected] == "add")
        #expect(overlay.barHintsForTesting.map(\.label) == ["Add Workspace"])

        send(#selector(NSResponder.moveUp(_:)), to: overlay)
        #expect(shape(of: overlay)[overlay.selected] == "new")
        #expect(overlay.barHintsForTesting.map(\.label) == ["New Workspace"])
    }

    @Test func anOpenWorkspace_addsRenameAndClose_whichActOnTheSelectedOne_notTheCurrent() {
        let alpha = path("alpha")
        let beta = path("beta")
        var renamed: [WorkspaceID] = []
        var closed: [WorkspaceID] = []
        let overlay = makeRepoPicker(
            entries: [workspace("alpha", path: alpha), workspace("beta", path: beta)],
            open: [
                running(window: 1, id: 1, name: "alpha", folder: alpha, isWorktree: false),
                running(window: 1, id: 2, name: "beta", folder: beta, isWorktree: false),
            ],
            current: WorkspaceID(raw: 1), onRename: { renamed.append($0) }, onClose: { closed.append($0) })
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(beta, "one"), for: beta)
        #expect(shape(of: overlay)[overlay.selected] == "open:beta")

        #expect(
            menu(of: overlay) == [
                ["Switch", "Show Worktrees", "New Worktree…"], ["Rename Workspace", "Close Workspace"],
            ])
        let keys = menuKeys(of: overlay)
        #expect(keys["Rename Workspace"] == nil, "its shortcut renames the current workspace")
        #expect(keys["Close Workspace"] == nil, "its shortcut closes the current workspace")

        choose("Rename Workspace", in: overlay)
        choose("Close Workspace", in: overlay)

        #expect(renamed == [WorkspaceID(raw: 2)])
        #expect(closed == [WorkspaceID(raw: 2)])
    }

    @Test func aWorkspaceOpenInAnotherWindow_offersNeitherRenameNorClose() {
        let repo = path("alpha")
        let overlay = makeRepoPicker(
            entries: [workspace("alpha", path: repo)],
            elsewhere: [running(window: 2, name: "alpha", folder: repo, isWorktree: false)])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "one"), for: repo)

        #expect(menu(of: overlay) == [["Switch", "Show Worktrees", "New Worktree…"]])
    }

    @Test func editWorkspace_isOfferedForAConfiguredWorkspaceOnThisMac_andEditsThatRows() throws {
        let alpha = path("alpha")
        let beta = path("beta")
        let entries = [workspace("alpha", path: alpha), workspace("beta", path: beta)]
        func edited(
            _ row: String, open: [RunningWorkspace] = [], elsewhere: [RunningWorkspace] = []
        ) throws -> [String] {
            var edited: [String] = []
            let overlay = makeRepoPicker(
                entries: entries, open: open, elsewhere: elsewhere, onEdit: { edited.append($0.title) })
            mount(overlay)
            let items = overlay.menuGroups(at: try self.row(row, in: overlay)).joined()
            for item in items where item.title == "Edit Workspace…" { item.run() }
            return edited
        }
        func openBeta(isConfigured: Bool) -> RunningWorkspace {
            running(window: 1, name: "beta", folder: beta, isWorktree: false, isConfigured: isConfigured)
        }

        #expect(try edited("workspace:beta") == ["beta"])
        #expect(try edited("open:beta", open: [openBeta(isConfigured: true)]) == ["beta"])
        #expect(try edited("open:beta", elsewhere: [openBeta(isConfigured: true)]) == ["beta"])
        #expect(try edited("open:beta", open: [openBeta(isConfigured: false)]).isEmpty, "an unconfigured workspace")
    }

    @Test(arguments: [("api logs", ["api logs"]), ("renamed", [])])
    func editWorkspace_ofEntriesSharingAFolder_editsTheOneThatIsOpen_orIsNotOffered(name: String, expected: [String])
        throws
    {
        let shared = path("api")
        var edited: [String] = []
        let overlay = makeRepoPicker(
            entries: [workspace("api", path: shared), workspace("api logs", path: shared)],
            open: [running(window: 1, name: name, folder: shared, isWorktree: false, isConfigured: true)],
            onEdit: { edited.append($0.title) })
        mount(overlay)

        let items = overlay.menuGroups(at: try row("open:\(name)", in: overlay)).joined()
        for item in items where item.title == "Edit Workspace…" { item.run() }

        #expect(edited == expected)
    }

    @Test func aConfiguredWorkspaceOnAnotherMachine_offersNoEditWorkspace() {
        let overlay = makeMachinePicker(
            open: [
                running(
                    window: 1, name: "api", folder: path("api"), isWorktree: false, machine: "air", isConfigured: true)
            ],
            load: { [api = workspace("api", path: path("api")), site = workspace("site", path: path("site"))] in
                $0([api, site])
            })
        mount(overlay)
        overlay.stepOntoAWorkspace()

        let titles = overlay.rowViews.indices.flatMap { overlay.menuGroups(at: $0).joined().map(\.title) }
        #expect(titles.contains("Rename Workspace"), "premise: the machine's workspaces are listed")
        #expect(!titles.contains("Edit Workspace…"))
    }

    @Test func anotherMachinesWorkspaces_offerNoNewWorktree_andAClosedOneHasNoActions() {
        let overlay = makeMachinePicker(
            open: [running(window: 1, name: "api", folder: path("api"), isWorktree: false, machine: "air")],
            load: { [entry = workspace("site", path: path("site"))] in $0([entry]) })
        mount(overlay)
        overlay.stepOntoAWorkspace()

        #expect(selectedTitle(in: overlay) == "api")
        #expect(menu(of: overlay) == [["Switch"], ["Rename Workspace", "Close Workspace"]])

        send(#selector(NSResponder.moveDown(_:)), to: overlay)

        #expect(selectedTitle(in: overlay) == "site")
        #expect(overlay.barHintsForTesting.map(\.label) == ["Open"])
    }

    @Test func theFoldAndWorktreeItems_runWhatTheirShortcutsRun() {
        let repo = path("alpha")
        var created = 0
        var removed = 0
        let overlay = makeRepoPicker(
            entries: [workspace("alpha", path: repo)], onCreateWorktree: { created += 1 },
            onRemoveWorktree: { removed += 1 })
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "one"), for: repo)

        choose("Show Worktrees", in: overlay)
        #expect(listed(in: overlay) == ["workspace:alpha", "worktree:one"])

        send(#selector(NSResponder.moveDown(_:)), to: overlay)
        choose("New Worktree…", in: overlay)
        choose("Remove Worktree…", in: overlay)
        #expect((created, removed) == (1, 1))

        #expect(overlay.handle(.command(.createWorktree)))
        #expect(overlay.handle(.command(.removeWorktree)))
        #expect((created, removed) == (2, 2))
        #expect(!overlay.handle(.command(.newTab)))
    }

    @Test func theReturnHint_namesWhatTheSelectedRowDoes() {
        let repo = path("alpha")
        let overlay = makeRepoPicker(entries: [workspace("alpha", path: repo)])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "one"), for: repo)
        toggleFold("workspace:alpha", in: overlay)

        #expect(hintIsShown("Open", in: overlay))
        #expect(!hintIsShown("New Workspace", in: overlay), "Return on a workspace makes none")

        send(#selector(NSResponder.moveDown(_:)), to: overlay)

        #expect(hintIsShown("Open", in: overlay), "and on the worktree under it")

        type("zz", into: overlay)

        #expect(hintIsShown("New Workspace", in: overlay), "↵ makes one when the query matches nothing")
        #expect(!hintIsShown("Open", in: overlay), "it opens nothing")
    }

    @Test func overAnOpenWorkspace_theReturnHintSaysSwitch() {
        let open = path("alpha")
        let overlay = makeRepoPicker(
            entries: [workspace("alpha", path: open), workspace("beta", path: path("beta"))],
            openState: { $0 == open ? .here : .closed })
        mount(overlay)
        overlay.stepOntoAWorkspace()

        #expect(hintIsShown("Switch", in: overlay), "↵ on an open workspace switches to it")

        send(#selector(NSResponder.moveDown(_:)), to: overlay)

        #expect(!hintIsShown("Switch", in: overlay), "a closed one opens")
    }

    @Test func aWorktreeOpenInItsMirroredSubfolder_leavesConfigured_withoutThatFolderOnDisk() async throws {
        let repo = path("mirror-repo").resolvingSymlinksInPath()
        git.repo(at: repo)
        defer { try? FileManager.default.removeItem(at: repo) }
        let package = repo.appendingPathComponent("pkg", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let tree = worktree(repo, "feat")
        let opened = tree.path.appendingPathComponent("pkg").standardizedFileURL
        let overlay = makeRepoPicker(
            entries: [workspace("mono", path: package)],
            open: [running(window: 1, name: "mono: feat", folder: opened)])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        await waitUntil("the repo root to be read off the main thread") {
            GitRepoStatus.repoRoot(package, on: .thisMac) != nil
        }

        overlay.setWorktrees(WorktreeListing(commonDir: repo, worktrees: [tree]), for: package)

        #expect(
            !(shape(of: overlay).contains("worktree:feat")),
            "the open workspace sits at the worktree's copy of pkg, which the picker never reads off disk")
        #expect(shape(of: overlay).contains("open:mono: feat"), "it is listed as open instead")
    }

    @Test func aWorktreeOpenHere_andInAnotherWindowAtItsRoot_isListedUnderOpen() async throws {
        let repo = path("both-repo").resolvingSymlinksInPath()
        git.repo(at: repo)
        defer { try? FileManager.default.removeItem(at: repo) }
        let package = repo.appendingPathComponent("pkg", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let tree = worktree(repo, "feat")
        let mirror = tree.path.appendingPathComponent("pkg").standardizedFileURL
        let root = tree.path.standardizedFileURL
        let overlay = makeRepoPicker(
            entries: [workspace("mono", path: package)],
            open: [running(window: 1, name: "mono: feat", folder: mirror)],
            elsewhere: [running(window: 2, name: "mono: feat", folder: root)])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        await waitUntil("the repo root to be read off the main thread") {
            GitRepoStatus.repoRoot(package, on: .thisMac) != nil
        }

        overlay.setWorktrees(WorktreeListing(commonDir: repo, worktrees: [tree]), for: package)

        let here = try #require(
            rowViews(in: overlay).firstIndex {
                ($0 as? WorkspacePickerRowView)?.running?.window == 1
            })
        #expect(state(at: here, in: overlay) == .open, "this window holds it, so it is switched to")
        #expect(
            !(shape(of: overlay).contains("worktree:feat")), "and it never doubles as a configured row under its parent"
        )
    }

    private func hintIsShown(_ label: String, in overlay: NSView) -> Bool {
        func walk(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(walk) }
        guard let bar = walk(overlay).compactMap({ $0 as? HintFooter }).first else { return false }
        return walk(bar).compactMap { $0 as? NSTextField }.contains {
            $0.stringValue == label && !$0.isHiddenOrHasHiddenAncestor
        }
    }

    @Test func aWorktreeBeingRemoved_rendersAsRemoving() {
        let repo = path("alpha")
        let removals = WorktreeRemovalTracker()
        let overlay = makeRepoPicker(entries: [workspace("alpha", path: repo)], removals: removals)
        mount(overlay)
        overlay.stepOntoAWorkspace()
        removals.begin(worktree(repo, "one").path)

        overlay.setWorktrees(listing(repo, "one", "two"), for: repo)
        toggleFold("workspace:alpha", in: overlay)

        #expect(listed(in: overlay) == ["workspace:alpha", "removing:one", "worktree:two"])
    }

    @Test func aWorktreeBeingRemoved_isSkippedByTheArrows() {
        let repo = path("alpha")
        let removals = WorktreeRemovalTracker()
        let overlay = makeRepoPicker(entries: [workspace("alpha", path: repo)], removals: removals)
        mount(overlay)
        overlay.stepOntoAWorkspace()
        removals.begin(worktree(repo, "one").path)
        overlay.setWorktrees(listing(repo, "one", "two"), for: repo)
        toggleFold("workspace:alpha", in: overlay)

        #expect(shape(of: overlay)[overlay.selected] == "workspace:alpha")
        send(#selector(NSResponder.moveDown(_:)), to: overlay)

        #expect(shape(of: overlay)[overlay.selected] == "worktree:two")
    }

    @Test func aRemovalStartingUnderAnOpenPicker_swapsTheRowInPlace() {
        let repo = path("alpha")
        let removals = WorktreeRemovalTracker()
        let overlay = makeRepoPicker(entries: [workspace("alpha", path: repo)], removals: removals)
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "one", "two"), for: repo)
        toggleFold("workspace:alpha", in: overlay)
        #expect(listed(in: overlay) == ["workspace:alpha", "worktree:one", "worktree:two"])

        removals.begin(worktree(repo, "one").path)
        overlay.refreshRemovalState()

        #expect(listed(in: overlay) == ["workspace:alpha", "removing:one", "worktree:two"])
    }

    @Test func relisting_dropsAWorktreeGitNoLongerReports() {
        let repo = path("alpha")
        let overlay = makeRepoPicker(entries: [workspace("alpha", path: repo)])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "one", "two"), for: repo)
        toggleFold("workspace:alpha", in: overlay)

        overlay.setWorktrees(listing(repo, "two"), for: repo)

        #expect(listed(in: overlay) == ["workspace:alpha", "worktree:two"])
    }

    @Test func aRemovalFailing_putsTheOrdinaryRowBack() {
        let repo = path("alpha")
        let removals = WorktreeRemovalTracker()
        let overlay = makeRepoPicker(entries: [workspace("alpha", path: repo)], removals: removals)
        mount(overlay)
        overlay.stepOntoAWorkspace()
        removals.begin(worktree(repo, "one").path)
        overlay.setWorktrees(listing(repo, "one", "two"), for: repo)
        toggleFold("workspace:alpha", in: overlay)

        removals.finish(worktree(repo, "one").path)
        overlay.refreshRemovalState()

        #expect(listed(in: overlay) == ["workspace:alpha", "worktree:one", "worktree:two"])
    }

    @Test func aRemovalThatLanded_takesTheRowOutBeforeTheRelist() {
        let repo = path("alpha")
        let removals = WorktreeRemovalTracker()
        let overlay = makeRepoPicker(entries: [workspace("alpha", path: repo)], removals: removals)
        mount(overlay)
        overlay.stepOntoAWorkspace()
        removals.begin(worktree(repo, "one").path)
        overlay.setWorktrees(listing(repo, "one", "two"), for: repo)
        toggleFold("workspace:alpha", in: overlay)

        removals.finish(worktree(repo, "one").path)
        overlay.dropWorktree(at: worktree(repo, "one").path, open: [])

        #expect(listed(in: overlay) == ["workspace:alpha", "worktree:two"])
    }

    @Test func aRemovalStartingOnTheSelectedRow_landsOnTheNextRowNotTheTop() {
        let repo = path("alpha")
        let removals = WorktreeRemovalTracker()
        let overlay = makeRepoPicker(entries: [workspace("alpha", path: repo)], removals: removals)
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "one", "two"), for: repo)
        toggleFold("workspace:alpha", in: overlay)
        send(#selector(NSResponder.moveDown(_:)), to: overlay)
        #expect(shape(of: overlay)[overlay.selected] == "worktree:one")

        removals.begin(worktree(repo, "one").path)
        overlay.refreshRemovalState()

        #expect(shape(of: overlay)[overlay.selected] == "worktree:two")

        removals.finish(worktree(repo, "one").path)
        overlay.dropWorktree(at: worktree(repo, "one").path, open: [])

        #expect(shape(of: overlay)[overlay.selected] == "worktree:two")
    }

    @Test func aSelectedRowThatDisappears_landsOnTheRowThatTookItsPlace() {
        let repo = path("alpha")
        let overlay = makeRepoPicker(entries: [workspace("alpha", path: repo)])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "one", "two"), for: repo)
        toggleFold("workspace:alpha", in: overlay)
        send(#selector(NSResponder.moveDown(_:)), to: overlay)

        overlay.setWorktrees(listing(repo, "two"), for: repo)

        #expect(shape(of: overlay)[overlay.selected] == "worktree:two")
    }

    @Test func anOpenWorktreeRemovedOutsideZenTerm_saysSoAndStillSwitches() throws {
        let repo = path("alpha")
        let tree = worktree(repo, "one")
        var switched: WorkspaceID?
        let overlay = makeRepoPicker(
            entries: [workspace("alpha", path: repo)],
            open: [
                running(window: 1, name: "alpha", folder: repo, isWorktree: false),
                running(window: 1, name: "alpha: one", folder: tree.path, removedWorktreeName: "one"),
            ],
            onSwitch: { switched = $0 })
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "one"), for: repo)
        send(#selector(NSResponder.moveDown(_:)), to: overlay)

        #expect(shape(of: overlay)[overlay.selected] == "open:alpha: one")
        #expect(rightColumn(of: overlay.rowViews[overlay.selected]) == "removed")
        #expect(overlay.selectedWorktree == nil, "a listing that still has it does not make ⌘⇧⌫ remove it again")
        #expect(overlay.selectedRemovedWorkspace?.name == "alpha: one", "⌘⇧⌫ closes it instead")
        #expect(menu(of: overlay) == [["Close Workspace"]])
        #expect(menuKeys(of: overlay) == ["Close Workspace": "⌘⇧⌫"])
        #expect(overlay.barHintsForTesting.map(\.label) == ["Switch", "Actions"])

        pressReturn(on: overlay)

        #expect(switched == WorkspaceID(raw: 1))
    }

    @Test func anOpenWorktreeBeingRemoved_rendersAsRemoving() throws {
        let repo = path("alpha")
        let tree = worktree(repo, "one")
        let removals = WorktreeRemovalTracker()
        let overlay = makeRepoPicker(
            entries: [workspace("alpha", path: repo)],
            open: [
                running(window: 1, name: "alpha", folder: repo, isWorktree: false),
                running(window: 1, name: "alpha: one", folder: tree.path),
            ],
            removals: removals)
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "one"), for: repo)
        send(#selector(NSResponder.moveDown(_:)), to: overlay)
        #expect(shape(of: overlay)[overlay.selected] == "open:alpha: one")

        removals.begin(tree.path)
        overlay.refreshRemovalState()

        #expect(listed(in: overlay) == ["open:alpha", "removing:one"])
        #expect(!overlay.isSelectable(at: try row("removing:one", in: overlay)), "a row being removed takes no chord")
        #expect(shape(of: overlay)[overlay.selected] == "open:alpha", "nothing sits below it, so the nearest row above")
    }

    @Test func anOpenWorktreeRemoved_leavesItsOpenGroupWithThePickerUp() {
        let repo = path("alpha")
        let tree = worktree(repo, "one")
        let parent = running(window: 1, name: "alpha", folder: repo, isWorktree: false)
        let removals = WorktreeRemovalTracker()
        let overlay = makeRepoPicker(
            entries: [workspace("alpha", path: repo)],
            open: [parent, running(window: 1, name: "alpha: one", folder: tree.path)],
            removals: removals)
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "one"), for: repo)
        removals.begin(tree.path)
        overlay.refreshRemovalState()

        removals.finish(tree.path)
        overlay.dropWorktree(at: tree.path, open: [parent])

        #expect(listed(in: overlay) == ["open:alpha"])
    }

    @Test func aWorktreeRemovedElsewhere_takesItsRow_andItsClosedParentMovesToTheClosedWorkspaces() {
        let repo = path("alpha")
        let tree = worktree(repo, "one")
        let removals = WorktreeRemovalTracker()
        let overlay = makeRepoPicker(
            entries: [workspace("alpha", path: repo)],
            elsewhere: [
                RunningWorkspace(
                    window: 2, id: nil, name: "alpha", folder: repo, isWorktree: false, removedWorktreeName: nil),
                running(window: 2, name: "alpha: one", folder: tree.path),
            ],
            removals: removals)
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "one"), for: repo)
        #expect(
            listed(in: overlay) == ["workspace:alpha", "open:alpha: one"],
            "the closed parent leads its open worktree's group, and is not repeated below")

        overlay.dropWorktree(at: tree.path, open: [])

        #expect(listed(in: overlay) == ["workspace:alpha"])
    }

    @Test func closedWorktrees_openFolded_andTabShowsAndHidesThem() throws {
        let repo = path("alpha")
        let overlay = makeRepoPicker(entries: [workspace("alpha", path: repo), workspace("beta")])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "one", "two"), for: repo)
        #expect(listed(in: overlay) == ["workspace:alpha", "workspace:beta"])
        let lead = try workspaceRow("workspace:alpha", in: overlay)
        #expect(lead.accessibilityValue() as? String == "folded")
        #expect(
            overlay.barHintsForTesting.prefix(2) == [
                HintFooter.Hint(keys: RowMenu.returnKey, label: "Open"),
                HintFooter.Hint(keys: "⇥", label: "Show Worktrees"),
            ])

        #expect(pressTab(on: overlay))

        #expect(listed(in: overlay) == ["workspace:alpha", "worktree:one", "worktree:two", "workspace:beta"])
        #expect(overlay.rowViews[overlay.selected] === lead, "the workspace stays selected, on the same row")
        #expect(lead.accessibilityValue() as? String == "unfolded")
        #expect(barFold(in: overlay) == "Hide Worktrees")

        pressTab(on: overlay)

        #expect(listed(in: overlay) == ["workspace:alpha", "workspace:beta"])
        #expect(overlay.rowViews[overlay.selected] === lead)
    }

    @Test func tabOnAClosedWorktree_foldsItsGroup_andSelectsTheWorkspace() {
        let repo = path("beta")
        let overlay = makeRepoPicker(entries: [workspace("alpha"), workspace("beta", path: repo)])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "one", "two"), for: repo)
        toggleFold("workspace:beta", in: overlay)
        send(#selector(NSResponder.moveDown(_:)), to: overlay)
        send(#selector(NSResponder.moveDown(_:)), to: overlay)
        #expect(shape(of: overlay)[overlay.selected] == "worktree:two")
        #expect(barFold(in: overlay) == "Hide Worktrees")

        pressTab(on: overlay)

        #expect(listed(in: overlay) == ["workspace:alpha", "workspace:beta"])
        #expect(shape(of: overlay)[overlay.selected] == "workspace:beta")
    }

    @Test func tabOnAnOpenWorktree_foldsAnUnfoldedGroup_andDoesNothingInAFoldedOne() throws {
        let repo = path("alpha")
        let overlay = makeRepoPicker(
            entries: [workspace("alpha", path: repo)],
            open: [
                running(window: 1, name: "alpha", folder: repo, isWorktree: false),
                running(window: 1, name: "alpha: one", folder: worktree(repo, "one").path),
            ])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "one", "two"), for: repo)
        #expect(listed(in: overlay) == ["open:alpha", "open:alpha: one"], "an open worktree stays outside the fold")
        #expect(
            try workspaceRow("open:alpha", in: overlay).accessibilityValue() as? String
                == "Open, folded")
        send(#selector(NSResponder.moveDown(_:)), to: overlay)
        #expect(shape(of: overlay)[overlay.selected] == "open:alpha: one")
        #expect(barFold(in: overlay) == nil)

        #expect(pressTab(on: overlay), "the search field keeps the keyboard")

        #expect(listed(in: overlay) == ["open:alpha", "open:alpha: one"])
        #expect(shape(of: overlay)[overlay.selected] == "open:alpha: one")

        toggleFold("open:alpha", in: overlay)
        send(#selector(NSResponder.moveDown(_:)), to: overlay)
        #expect(listed(in: overlay) == ["open:alpha", "open:alpha: one", "worktree:two"])
        #expect(barFold(in: overlay) == "Hide Worktrees")

        pressTab(on: overlay)

        #expect(listed(in: overlay) == ["open:alpha", "open:alpha: one"])
        #expect(shape(of: overlay)[overlay.selected] == "open:alpha")
    }

    @Test func tabWhereNothingFolds_doesNothing_andStaysInTheField() {
        let overlay = makeRepoPicker(entries: [workspace("alpha")])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        let before = shape(of: overlay)
        #expect(before[overlay.selected] == "workspace:alpha")
        #expect(barFold(in: overlay) == nil)
        #expect(pressTab(on: overlay))

        send(#selector(NSResponder.moveUp(_:)), to: overlay)
        #expect(before[overlay.selected] == "add")
        #expect(barFold(in: overlay) == nil)
        #expect(pressTab(on: overlay))

        #expect(shape(of: overlay) == before)
        #expect(before[overlay.selected] == "add")
    }

    @Test func theChevron_togglesItsOwnWorkspace_withoutOpeningIt() throws {
        let repo = path("beta")
        var chosen: [Workspace] = []
        let overlay = makeRepoPicker(
            entries: [workspace("alpha"), workspace("beta", path: repo)], onChoose: { ws, _ in chosen.append(ws) })
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "one"), for: repo)
        #expect(shape(of: overlay)[overlay.selected] == "workspace:alpha")
        let chevron = try #require(
            descendants(of: try workspaceRow("workspace:beta", in: overlay)).compactMap { $0 as? AppButton }.first)

        chevron.onTap()

        #expect(listed(in: overlay) == ["workspace:alpha", "workspace:beta", "worktree:one"])
        #expect(shape(of: overlay)[overlay.selected] == "workspace:beta")
        #expect(chosen.isEmpty)
    }

    @Test func worktreesThatLoadUnderAFold_moveNothing() throws {
        let repo = path("alpha")
        let overlay = makeRepoPicker(entries: [workspace("alpha", path: repo), workspace("beta")])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "one"), for: repo)
        let views = overlay.rowViews.map(ObjectIdentifier.init)
        let selected = overlay.selected

        overlay.setWorktrees(listing(repo, "one", "two", "three"), for: repo)

        #expect(overlay.rowViews.map(ObjectIdentifier.init) == views)
        #expect(overlay.selected == selected)
        #expect(
            try workspaceRow("workspace:alpha", in: overlay).accessibilityValue() as? String
                == "folded")

        overlay.setWorktrees(listing(repo), for: repo)

        #expect(try workspaceRow("workspace:alpha", in: overlay).accessibilityValue() == nil)
        #expect(barFold(in: overlay) == nil)
    }

    @Test func clearingASearch_bringsBackTheFoldsFromBeforeIt() {
        let alpha = path("alpha")
        let beta = path("beta")
        let overlay = makeRepoPicker(entries: [workspace("alpha", path: alpha), workspace("beta", path: beta)])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(alpha, "fix"), for: alpha)
        overlay.setWorktrees(listing(beta, "fix-two"), for: beta)
        toggleFold("workspace:alpha", in: overlay)
        let before = listed(in: overlay)

        type("fix", into: overlay)
        toggleFold("workspace:alpha", in: overlay)
        #expect(listed(in: overlay) == ["workspace:alpha", "workspace:beta", "worktree:fix-two"])
        overlay.refreshRemovalState()
        #expect(!listed(in: overlay).contains("worktree:fix"), "a reload during the search keeps what Tab did")

        type("", into: overlay)

        #expect(listed(in: overlay) == before)
    }

    private func menu(of overlay: RepoPickerOverlay) -> [[String]] {
        overlay.menuGroups(at: overlay.selected).map { $0.map(\.title) }
    }

    private func menuKeys(of overlay: RepoPickerOverlay) -> [String: String] {
        overlay.menuGroups(at: overlay.selected).joined().reduce(into: [:]) { keys, item in
            if case .keycap(let key) = RowMenu.content(item).trailing { keys[item.title] = key }
        }
    }

    private func choose(_ title: String, in overlay: RepoPickerOverlay) {
        guard let item = overlay.menuGroups(at: overlay.selected).joined().first(where: { $0.title == title }) else {
            Issue.record("no item \(title)")
            return
        }
        item.run()
    }

    private func barFold(in overlay: RepoPickerOverlay) -> String? {
        overlay.barHintsForTesting.first { $0.keys == "⇥" }?.label
    }

    private func workspaceRow(_ name: String, in overlay: RepoPickerOverlay) throws -> WorkspacePickerRowView {
        try #require(overlay.rowViews[try row(name, in: overlay)] as? WorkspacePickerRowView)
    }

    private func toggleFold(_ name: String, in overlay: RepoPickerOverlay) {
        guard let index = shape(of: overlay).firstIndex(of: name) else {
            Issue.record("no row \(name)")
            return
        }
        _ = overlay.toggleFold(at: index)
    }

    @discardableResult
    private func pressTab(on overlay: PaletteOverlay) -> Bool {
        send(#selector(NSResponder.insertTab(_:)), to: overlay)
    }

    private func shape(of overlay: RepoPickerOverlay) -> [String] {
        overlay.rowViews.map { view in
            if let removing = view as? WorkspacePickerRemovingRowView {
                return "removing:\(removing.name)"
            }
            if let action = view as? WorkspacePickerActionRowView {
                return action.title.hasPrefix("New Workspace") ? "new" : "add"
            }
            if let header = view as? PaletteSectionHeader { return "# \(header.title)" }
            guard let row = view as? WorkspacePickerRowView else { return "?" }
            if let worktree = row.worktree {
                return "worktree:\(worktree.name)"
            }
            if let workspace = row.workspace {
                return "workspace:" + workspace.title
            }
            if let running = row.running {
                return (running.id == nil ? "ghost:" : "open:") + running.name
            }
            return "?"
        }
    }

    // Every row but the headings and the New group.
    private func listed(in overlay: RepoPickerOverlay) -> [String] {
        shape(of: overlay).filter { !$0.hasPrefix("#") && $0 != "new" && $0 != "add" }
    }

    private func row(_ name: String, in overlay: RepoPickerOverlay) throws -> Int {
        try #require(shape(of: overlay).firstIndex(of: name))
    }

    private func worktreeRow(in overlay: RepoPickerOverlay) throws -> WorkspacePickerRowView {
        try #require(overlay.rowViews.lazy.compactMap { $0 as? WorkspacePickerRowView }.first { $0.worktree != nil })
    }

    @Test func withNothingConfigured_theListIsTheNewGroup() {
        let overlay = makeRepoPicker(entries: [])
        mount(overlay)
        overlay.stepOntoAWorkspace()

        #expect(shape(of: overlay) == ["# New", "new", "add"], "the first run a new user sees")
    }

    @Test func anOpenWorktreeRow_stillAnswersBothWorktreeChords() throws {
        let repo = path("alpha")
        let tree = worktree(repo, "one")
        let overlay = makeRepoPicker(
            entries: [workspace("alpha", path: repo)],
            open: [
                running(window: 1, name: "alpha", folder: repo, isWorktree: false),
                running(window: 1, name: "alpha: one", folder: tree.path),
            ])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "one"), for: repo)
        send(#selector(NSResponder.moveDown(_:)), to: overlay)

        #expect(shape(of: overlay)[overlay.selected] == "open:alpha: one")
        let target = try #require(overlay.createTarget, "⌥⏎ still makes a worktree from it")
        #expect(target.workspace.title == "alpha", "carry comes from the configured parent")
        #expect(target.repo == tree.path)
        let selected = try #require(overlay.selectedWorktree, "⌘⇧⌫ still removes it")
        #expect(selected.worktree.branch == "one")
        #expect(selected.parent.title == "alpha")
    }

    @Test func aQueryMatchingOnlyAnOpenWorkspacesWorktree_keepsItUnderItsOpenParent() {
        let repo = path("alpha")
        let overlay = makeRepoPicker(
            entries: [workspace("alpha", path: repo)],
            open: [running(window: 1, name: "alpha", folder: repo, isWorktree: false)])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "one"), for: repo)

        type("one", into: overlay)

        #expect(
            listed(in: overlay) == ["open:alpha", "worktree:one"],
            "a worktree row never renders orphaned, and alpha is never redrawn as closed")
    }

    @Test func aQueryOnlyAWorktreeMatched_preselectsThatWorktree() {
        let repo = path("alpha")
        let overlay = makeRepoPicker(
            entries: [workspace("alpha", path: repo)],
            open: [running(window: 1, name: "alpha", folder: repo, isWorktree: false)])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "one"), for: repo)

        type("one", into: overlay)

        #expect(
            shape(of: overlay)[overlay.selected] == "worktree:one", "the parent did not match, so ↵ must not land on it"
        )
    }

    @Test func aRevealThatFindsNoWindow_opensTheConfiguredWorkspaceInstead() {
        var chosen: Workspace?
        let repo = path("alpha")
        let overlay = makeRepoPicker(
            entries: [workspace("alpha", path: repo)],
            elsewhere: [running(window: 2, name: "alpha", folder: repo, isWorktree: false)],
            onChoose: { ws, _ in chosen = ws }, onReveal: { _, _ in false })
        mount(overlay)
        overlay.stepOntoAWorkspace()

        pressReturn(on: overlay)

        #expect(chosen?.title == "alpha", "the window holding it closed, so ⌘P keeps its promise and opens the entry")
    }

    @Test func aRevealThatFindsNoWindow_andNoEntry_dropsTheRowAndStays() {
        var chosen: Workspace?
        let overlay = makeRepoPicker(
            entries: [workspace("alpha", path: path("alpha"))],
            elsewhere: [running(window: 2, name: "Workspace 1", folder: path("home"), isWorktree: false)],
            onChoose: { ws, _ in chosen = ws }, onReveal: { _, _ in false })
        mount(overlay)
        overlay.stepOntoAWorkspace()

        pressReturn(on: overlay)

        #expect(chosen == nil, "an unconfigured workspace has no entry to fall back to")
        #expect(!(shape(of: overlay).contains("open:Workspace 1")), "the stale row goes in front of the person")
    }

    @Test func anOpenWorkspacesUnopenedWorktree_joinsItsOpenGroup() {
        let repo = path("alpha")
        let overlay = makeRepoPicker(
            entries: [workspace("alpha", path: repo)],
            open: [running(window: 1, name: "alpha", folder: repo, isWorktree: false)])
        mount(overlay)
        overlay.stepOntoAWorkspace()

        overlay.setWorktrees(listing(repo, "one"), for: repo)
        toggleFold("open:alpha", in: overlay)

        #expect(
            listed(in: overlay) == ["open:alpha", "worktree:one"], "a worktree sits under its parent, open or not"
        )
    }

    @Test func theClosedParentOfAnOpenWorktree_isAStop_andReturnOpensIt() {
        let repo = path("alpha")
        let tree = worktree(repo, "one")
        var chosen: [Workspace] = []
        let overlay = makeRepoPicker(
            entries: [workspace("alpha", path: repo)],
            open: [
                RunningWorkspace(
                    window: 1, id: nil, name: "alpha", folder: repo, isWorktree: false, removedWorktreeName: nil),
                running(window: 1, name: "alpha: one", folder: tree.path),
            ],
            onChoose: { ws, _ in chosen.append(ws) })
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "one"), for: repo)
        #expect(listed(in: overlay) == ["workspace:alpha", "open:alpha: one"])
        #expect(shape(of: overlay)[overlay.selected] == "open:alpha: one", "the first open row")

        send(#selector(NSResponder.moveUp(_:)), to: overlay)

        #expect(shape(of: overlay)[overlay.selected] == "workspace:alpha", "the closed parent is a stop")
        #expect(hintIsShown("Open", in: overlay))
        pressReturn(on: overlay)
        #expect(chosen.map(\.title) == ["alpha"])
    }

    @Test func returnOnAnOpenWorkspacesUnopenedWorktree_opensIt() {
        let repo = path("alpha")
        var chosen: Workspace?
        let overlay = makeRepoPicker(
            entries: [workspace("alpha", path: repo)],
            open: [running(window: 1, name: "alpha", folder: repo, isWorktree: false)],
            onChoose: { ws, _ in chosen = ws })
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "one"), for: repo)
        toggleFold("open:alpha", in: overlay)
        send(#selector(NSResponder.moveDown(_:)), to: overlay)

        pressReturn(on: overlay)

        #expect(chosen?.title == "alpha: one", "reachable from ⌘P while its parent is open")
    }

    @Test func withAnotherMachineInFocus_newOnThisMacOpensOnThisMac_andOnlyTheFocusedRowCarriesTheShortcut() throws {
        setKeymap([KeyChord(command: true, control: true, key: "t"): .command(.newWorkspace)])
        var opened: [String?] = []
        let overlay = makeMachinePicker(
            open: [running(window: 1, name: "site", folder: path("site"), isWorktree: false, machine: "air")],
            current: WorkspaceID(raw: 1), onOpenOnMachine: { machine, _ in opened.append(machine) })
        mount(overlay)
        overlay.stepOntoAWorkspace()
        let actions = overlay.rowViews.compactMap { $0 as? WorkspacePickerActionRowView }

        #expect(actions.map(\.title) == ["New Workspace on This Mac", "New Workspace on air", "Add Workspace…"])
        #expect(actions.map { $0.content.trailing != nil } == [false, true, false])
        #expect(!overlay.barHintsForTesting.contains { $0.label == "New" })

        overlay.activate(index: try #require(overlay.rowViews.firstIndex { $0 === actions[0] }), modifiers: [])

        #expect(opened == [nil])
    }

    @Test func withTheMachineInFocusOffline_theSelectionStartsOnNewForThisMac() {
        let overlay = makeMachinePicker(
            open: [running(window: 1, name: "site", folder: path("site"), isWorktree: false, machine: "air")],
            current: WorkspaceID(raw: 1), state: .unreachable)
        mount(overlay)

        #expect(shape(of: overlay) == ["# New", "new", "add", "# air", "open:site"])
        #expect(selectedTitle(in: overlay) == "New Workspace on This Mac")
    }

    @Test func withASecondMachine_thePickerOpensOnNewForThisMac() {
        let overlay = makeMachinePicker(
            open: [running(window: 1, name: "site", folder: path("site"), isWorktree: false, machine: "air")],
            current: WorkspaceID(raw: 1))
        mount(overlay)

        #expect(selectedTitle(in: overlay) == "New Workspace on This Mac")
    }

    @Test func workspacesThatLoadLate_leaveTheSelectionOnNewWorkspace() {
        var finish: (([Workspace]) -> Void)?
        let overlay = makeMachinePicker(
            open: [running(window: 1, name: "here", folder: path("here"), isWorktree: false)],
            current: WorkspaceID(raw: 1), load: { finish = $0 })
        mount(overlay)

        finish?([workspace("site", path: path("site"))])

        #expect(selectedTitle(in: overlay) == "New Workspace on This Mac")
    }

    @Test func aRemoteRowAtAThisMacEntrysPath_neverUsesThatFolder() throws {
        let repo = path("alpha")
        let tree = worktree(repo, "one")
        GitRepoStatus.setWorktreesForTesting(listing(repo, "one"), for: repo)
        var chosen: [String] = []
        var opened: [String?] = []
        let overlay = makeMachinePicker(
            entries: [workspace("alpha", path: repo)],
            elsewhere: [
                running(window: 2, name: "remote", folder: repo, isWorktree: false, machine: "air", isConfigured: true),
                running(window: 2, name: "remote tree", folder: tree.path, machine: "air"),
            ],
            load: { [entry = workspace("remote", path: repo)] in $0([entry]) },
            onChoose: { workspace, _ in chosen.append(workspace.title) },
            onOpenOnMachine: { machine, workspace in
                opened.append(machine)
                #expect(workspace?.title == "remote")
            })
        mount(overlay)
        overlay.stepOntoAWorkspace()

        #expect(listed(in: overlay).contains("workspace:alpha"), "This Mac's entry still reads as closed")
        #expect(selectedTitle(in: overlay) == "remote")
        #expect(overlay.createTarget == nil)
        pressReturn(on: overlay)
        #expect(chosen.isEmpty)
        #expect(opened == ["id-air"], "a reveal that finds no window opens the machine's own entry")

        send(#selector(NSResponder.moveDown(_:)), to: overlay)

        #expect(shape(of: overlay)[overlay.selected] == "open:remote tree")
        #expect(overlay.createTarget == nil)
        #expect(overlay.selectedWorktree == nil)
    }

    @Test func aRenamedWorktree_showsItsName_withItsBranchAtTheRight() throws {
        var renamed = running(window: 1, name: "Login", folder: path("one"))
        renamed.pinnedName = "Login"
        renamed.originName = "fix/login"
        let overlay = makeRepoPicker(entries: [], open: [renamed])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        let row = try #require(overlay.rowViews[overlay.selected] as? WorkspacePickerRowView)

        #expect(row.title == "Login")
        #expect(rightColumn(of: row) == "fix/login")
        #expect(row.accessibilityValue() as? String == "worktree at fix/login, Open")

        type("fix/log", into: overlay)
        #expect(listed(in: overlay) == ["open:Login"], "the branch it shows finds it")
    }

    @Test func aReusedParent_isContextOnlyWhileAQueryKeepsItForItsWorktree() throws {
        let repo = path("alpha")
        let overlay = makeRepoPicker(entries: [workspace("alpha", path: repo)])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        overlay.setWorktrees(listing(repo, "hotfix"), for: repo)
        let parent = try #require(
            overlay.rowViews[try row("workspace:alpha", in: overlay)] as? WorkspacePickerRowView)
        #expect(!parent.isContext)

        type("hotfix", into: overlay)
        #expect(overlay.rowViews.contains { $0 === parent }, "premise: the row is reused")
        #expect(parent.isContext)

        type("alpha", into: overlay)
        #expect(!parent.isContext)
    }

    @Test func addWorkspace_takesTheSelectionOnlyWhenTheQuerySpellsIt_andNoWorkspaceMatches() {
        let overlay = makeRepoPicker(entries: [workspace("my-aws", path: path("my-aws"))])
        mount(overlay)
        overlay.stepOntoAWorkspace()

        type("aws", into: overlay)
        #expect(shape(of: overlay).prefix(2) == ["new", "add"])
        #expect(selectedTitle(in: overlay) == "my-aws", "Add Workspace… scores higher here")

        type("work", into: overlay)
        #expect(shape(of: overlay) == ["new", "add"])
        #expect(selectedTitle(in: overlay) == "New Workspace “work”")

        type("add", into: overlay)
        #expect(selectedTitle(in: overlay) == "Add Workspace…")
    }

    @Test func aMachinesName_selectsItsFirstWorkspace_ratherThanNamingANewOne() {
        let overlay = makeMachinePicker(load: { [entry = workspace("site", path: path("site"))] in $0([entry]) })
        mount(overlay)
        overlay.stepOntoAWorkspace()

        type("air", into: overlay)

        #expect(shape(of: overlay) == ["new", "# air", "workspace:site"])
        #expect(selectedTitle(in: overlay) == "site")
    }

    @Test func aWorktreeThatSwitchesBranch_isRetitledByTheNextListing() throws {
        let repo = path("alpha")
        let overlay = makeRepoPicker(entries: [workspace("alpha", path: repo)])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        let tree = worktree(repo, "one")
        overlay.setWorktrees(WorktreeListing(commonDir: repo, worktrees: [tree]), for: repo)
        toggleFold("workspace:alpha", in: overlay)
        let switched = Worktree(path: tree.path, branch: "two", head: tree.head, isLocked: false)

        overlay.setWorktrees(WorktreeListing(commonDir: repo, worktrees: [switched]), for: repo)

        #expect(try worktreeRow(in: overlay).title == "two")
    }

    @Test(arguments: [false, true])
    func aBetterMatchThatArrivesDuringASearch_takesTheSelection_unlessItMoved(moved: Bool) {
        let repo = path("hotfix-tools")
        let overlay = makeRepoPicker(entries: [workspace("hotfix tools", path: repo), workspace("hotfix notes")])
        mount(overlay)
        overlay.stepOntoAWorkspace()
        type("hotfix", into: overlay)
        if moved { send(#selector(NSResponder.moveDown(_:)), to: overlay) }
        let before = selectedTitle(in: overlay)

        overlay.setWorktrees(listing(repo, "hotfix"), for: repo)

        #expect(selectedTitle(in: overlay) == (moved ? before : "hotfix"))
    }

    private func selectedTitle(in overlay: RepoPickerOverlay) -> String? {
        (overlay.rowViews[overlay.selected] as? ListRow)?.title
    }

    private func makeMachinePicker(
        entries: [Workspace] = [], open: [RunningWorkspace] = [], elsewhere: [RunningWorkspace] = [],
        current: WorkspaceID? = nil, state: TerminalKit.Machine.State = .connected,
        load: @escaping (@escaping ([Workspace]) -> Void) -> Void = { _ in },
        onChoose: @escaping (Workspace, WorktreeOrigin?) -> Void = { _, _ in },
        onOpenOnMachine: @escaping (String?, Workspace?) -> Void = { _, _ in }
    ) -> RepoPickerOverlay {
        RepoPickerOverlay(
            entries: entries, open: open, elsewhere: elsewhere, current: current, onChoose: onChoose,
            onAddWorkspace: {}, machines: [TerminalKit.Machine(id: "id-air", name: "air", state: state)],
            loadMachineWorkspaces: { _, done in load(done) }, onOpenOnMachine: onOpenOnMachine, onDismiss: {})
    }

    private func rowViews(in overlay: RepoPickerOverlay) -> [PaletteRowView] { overlay.rowViews }

    private func shownStateWords(in overlay: RepoPickerOverlay) -> [String] {
        overlay.rowViews.compactMap { ($0 as? WorkspacePickerRowView)?.content.titleSuffix }
    }

    private func state(at index: Int, in overlay: RepoPickerOverlay) -> WorkspacePickerList.State? {
        (overlay.rowViews[index] as? WorkspacePickerRowView)?.state
    }

    private func running(
        window: Int, id: Int = 1, name: String, folder: URL, isWorktree: Bool = true,
        removedWorktreeName: String? = nil, machine: String? = nil, isConfigured: Bool = false
    ) -> RunningWorkspace {
        RunningWorkspace(
            window: window, id: WorkspaceID(raw: id), name: name, folder: folder, isWorktree: isWorktree,
            removedWorktreeName: removedWorktreeName, machine: machine, isConfigured: isConfigured)
    }

    private func path(_ name: String) -> URL {
        repoRoot
            .appendingPathComponent("zenterm-wt-\(name)", isDirectory: true)
            .standardizedFileURL
    }

    private func worktree(_ repo: URL, _ branch: String) -> Worktree {
        Worktree(
            path:
                worktreeRoot
                .appendingPathComponent(repo.lastPathComponent, isDirectory: true)
                .appendingPathComponent(WorktreeStore.slug(forText: branch), isDirectory: true)
                .standardizedFileURL,
            branch: branch, head: "0000000", isLocked: false)
    }

    private func rightColumn(of row: NSView) -> String? {
        guard let detail = (row as? SelectableRowView)?.detail, !detail.isEmpty else { return nil }
        return detail
    }

    private func listing(_ repo: URL, _ branches: String...) -> WorktreeListing {
        WorktreeListing(
            commonDir: repo.appendingPathComponent(".git"),
            worktrees: branches.map { worktree(repo, $0) })
    }

    private func workspace(_ title: String, path: URL = FileManager.default.temporaryDirectory)
        -> Workspace
    {
        Workspace(title: title, path: path, tabs: [], env: [:])
    }

    private func setKeymap(_ map: Keymap) {
        var overridden = originalKeymap
        overridden.keymap = map
        GeneralConfig.setCurrentForTesting(overridden)
    }

    private func makeRepoPicker(
        entries: [Workspace], open: [RunningWorkspace] = [], elsewhere: [RunningWorkspace] = [],
        current: WorkspaceID? = nil, removals: WorktreeRemovalTracker = WorktreeRemovalTracker(),
        openState: @escaping (URL) -> WorkspaceOpenState = { _ in .closed },
        onChoose: @escaping (Workspace, WorktreeOrigin?) -> Void = { _, _ in },
        onSwitch: @escaping (WorkspaceID) -> Void = { _ in },
        onReveal: @escaping (Int, WorkspaceID) -> Bool = { _, _ in true },
        onCreateWorktree: @escaping () -> Void = {}, onRemoveWorktree: @escaping () -> Void = {},
        onEdit: @escaping (Workspace) -> Void = { _ in },
        onRename: @escaping (WorkspaceID) -> Void = { _ in }, onClose: @escaping (WorkspaceID) -> Void = { _ in }
    ) -> RepoPickerOverlay {
        RepoPickerOverlay(
            entries: entries, open: open, elsewhere: elsewhere, current: current,
            removals: removals, openState: openState, onChoose: onChoose, onSwitch: onSwitch, onReveal: onReveal,
            onAddWorkspace: {}, onCreateWorktree: onCreateWorktree, onRemoveWorktree: onRemoveWorktree,
            onEdit: onEdit, onRename: onRename, onClose: onClose, onDismiss: {})
    }

    private func mount(_ overlay: PaletteOverlay) {
        overlay.translatesAutoresizingMaskIntoConstraints = true
        overlay.frame = NSRect(x: 0, y: 0, width: 560, height: 420)
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func searchField(in overlay: PaletteOverlay) -> NSTextField {
        descendants(of: overlay).compactMap { $0 as? NSTextField }
            .first { ($0.delegate as? PaletteOverlay) === overlay }!
    }

    private func type(_ query: String, into overlay: PaletteOverlay) {
        let field = searchField(in: overlay)
        field.stringValue = query
        overlay.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: field))
    }

    private func pressReturn(on overlay: PaletteOverlay) {
        overlay.activate(index: overlay.selected, modifiers: [])
    }

    @discardableResult
    private func send(_ selector: Selector, to overlay: PaletteOverlay) -> Bool {
        overlay.control(searchField(in: overlay), textView: NSTextView(), doCommandBy: selector)
    }
}
