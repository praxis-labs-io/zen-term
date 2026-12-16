import Foundation
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct WorkspacePickerListTests {
    private let root = URL(fileURLWithPath: "/zenterm-picker-list", isDirectory: true)

    @Test func aWorktreeIsNamedByItsFolderAndItsBranch() {
        let row = WorkspacePickerList.Row.worktree(worktree("feature-x", branch: "fix/login"), parent: workspace("app"))

        #expect(WorkspacePickerList.names(of: row) == ["feature-x", "fix/login"])
        #expect(WorkspacePickerList.isNamed(row, "FEATURE-X"))
        #expect(WorkspacePickerList.isNamed(row, "fix/login"))
        #expect(!WorkspacePickerList.isNamed(row, "fix"))
        #expect(WorkspacePickerList.score(row, "feature-x") == FuzzyMatch.score("feature-x", "feature-x"))
    }

    @Test func aDetachedWorktreeIsNamedByTheShortHeadItShows() {
        let row = WorkspacePickerList.Row.worktree(
            worktree("scratch", branch: nil, head: "abcdef0123456789"), parent: workspace("app"))

        #expect(WorkspacePickerList.names(of: row) == ["scratch", "abcdef0"])
        #expect(WorkspacePickerList.isNamed(row, "abcdef0"))
    }

    @Test func theHeadingsNewRowsAndAnUnconfiguredParentMatchNoQuery() {
        let ghost = running("app", id: nil)
        for row in [
            WorkspacePickerList.Row.header("app"), .newWorkspace, .newOnMachine("app"),
            .closedParent(ghost, entry: nil), .unreadWorktrees(workspace("app"), name: "app", .retrying),
        ] {
            #expect(WorkspacePickerList.names(of: row).isEmpty)
            #expect(WorkspacePickerList.score(row, "app") == nil)
            #expect(!WorkspacePickerList.isNamed(row, "app"))
        }
    }

    @Test func aClosedParentIsNamedByItsConfiguredTitle_notTheRunningName() {
        let row = WorkspacePickerList.Row.closedParent(running("old-name", id: nil), entry: workspace("Renamed"))

        #expect(WorkspacePickerList.names(of: row) == ["Renamed"])
    }

    @Test func withNoQuery_theNewGroupLeads_thenEveryGroupInOrder() {
        let entries = [workspace("gamma"), workspace("alpha")]
        let machines = WorkspacePickerList.machines(
            open: [running("alpha")], elsewhere: [], entries: entries,
            listings: [:], configured: [], owners: [:])

        #expect(
            shape(WorkspacePickerList.list(machines, query: nil)) == [
                "# New", "new on:This Mac", "add", "# This Mac", "open:alpha", "workspace:gamma",
            ])
    }

    @Test func withAQuery_newWorkspaceLeads_andAnOpenMatchStaysAboveABetterClosedOne() {
        let entries = [workspace("apple"), workspace("app")]
        let machines = WorkspacePickerList.machines(
            open: [running("apple")], elsewhere: [], entries: entries, listings: [:], configured: [],
            owners: [:])

        #expect(
            shape(WorkspacePickerList.list(machines, query: "app")) == [
                "new", "# This Mac", "open:apple", "workspace:app",
            ])
    }

    @Test func closedWorkspacesThatScoreTheSame_sortByTitle() {
        let entries = [workspace("web-b"), workspace("web-a")]
        let machines = WorkspacePickerList.machines(
            open: [], elsewhere: [], entries: entries, listings: [:], configured: [], owners: [:])

        #expect(
            shape(WorkspacePickerList.list(machines, query: "web"))
                == ["new", "# This Mac", "workspace:web-a", "workspace:web-b"])
    }

    @Test func aQueryMatchingOnlyAWorktree_keepsItUnderItsParent() {
        let app = workspace("app")
        let other = workspace("other")
        let listings = [app.path: listing(worktree("feature-x", branch: "fix/login"), worktree("misc", branch: "misc"))]
        let machines = WorkspacePickerList.machines(
            open: [], elsewhere: [], entries: [other, app], listings: listings, configured: [app.path],
            owners: WorkspacePickerList.owners(among: [other, app], listings: listings))

        #expect(
            shape(WorkspacePickerList.list(machines, query: "login"))
                == ["new", "# This Mac", "workspace:app", "worktree:fix/login"])
        #expect(WorkspacePickerList.list(machines, query: "login").map(\.isContext) == [false, false, true, false])
        #expect(!WorkspacePickerList.list(machines, query: "app").contains { $0.isContext })
    }

    @Test func twoWorkspacesOfOneRepo_listItsWorktreesOnce_underTheFirst() {
        let first = workspace("first")
        let second = workspace("second")
        let shared = listing(worktree("feature-x", branch: "feature-x"))
        let listings = [first.path: shared, second.path: shared]
        let owners = WorkspacePickerList.owners(among: [first, second], listings: listings)
        let machines = WorkspacePickerList.machines(
            open: [], elsewhere: [], entries: [first, second], listings: listings,
            configured: [first.path, second.path], owners: owners)

        #expect(
            shape(WorkspacePickerList.list(machines, query: nil))
                == [
                    "# New", "new on:This Mac", "add", "# This Mac", "workspace:first", "workspace:second",
                ])
        #expect(WorkspacePickerList.list(machines, query: nil).compactMap { $0.fold?.workspace } == [first.path])
    }

    @Test func anOpenWorkspacesUnopenedWorktree_joinsItsOpenGroup_andAnOpenOneIsNotRepeated() {
        let app = workspace("app")
        let opened = worktree("opened", branch: "opened")
        let closed = worktree("closed", branch: "closed")
        let listings = [app.path: listing(opened, closed)]
        let machines = WorkspacePickerList.machines(
            open: [running("app"), running("opened", folder: opened.path, isWorktree: true)], elsewhere: [],
            entries: [app], listings: listings, configured: [app.path],
            owners: WorkspacePickerList.owners(among: [app], listings: listings))

        #expect(machines[0].groups.map(\.placement) == [.here])
        #expect(
            shape(machines[0].groups[0].rows.map { WorkspacePickerList.Line(row: $0) }) == [
                "open:app", "open:opened", "worktree:closed",
            ])
    }

    @Test func anOpenWorktreeWhoseParentIsClosed_leadsWithAClosedParentThatOpensIt() {
        let app = workspace("app")
        let ghost = running("app", id: nil)
        let machines = WorkspacePickerList.machines(
            open: [ghost, running("wt", folder: root.appendingPathComponent("wt"), isWorktree: true)],
            elsewhere: [], entries: [app], listings: [:], configured: [app.path], owners: [:])

        #expect(
            shape(WorkspacePickerList.list(machines, query: nil)) == [
                "# New", "new on:This Mac", "add", "# This Mac", "parent:app", "open:wt",
            ])
    }

    @Test func aGhostSurvivesOnlyAheadOfAWorktreeInItsWindow() {
        let ghost = running("app", id: nil)
        let wt = running("wt", isWorktree: true)
        let otherWindow = RunningWorkspace(
            window: 2, id: WorkspaceID(raw: 9), name: "wt", folder: wt.folder, isWorktree: true,
            removedWorktreeName: nil)

        #expect(WorkspacePickerList.droppingOrphanedGhosts([ghost, wt]) == [ghost, wt])
        #expect(WorkspacePickerList.droppingOrphanedGhosts([ghost]).isEmpty)
        #expect(WorkspacePickerList.droppingOrphanedGhosts([ghost, otherWindow]) == [otherWindow])
    }

    @Test func anotherMachinesOpenWorkspace_atTheSamePath_neverMarksThisMacsEntryOpen() {
        let app = workspace("app")
        var onAir = running("app")
        onAir.machine = "air"
        var ghostOnAir = running("app", id: nil)
        ghostOnAir.machine = "air"

        let machines = WorkspacePickerList.machines(
            open: [onAir], elsewhere: [ghostOnAir], entries: [app], listings: [:], configured: [app.path],
            owners: [:])

        #expect(
            shape(WorkspacePickerList.list(machines, query: nil)) == [
                "# New", "new on:This Mac", "add", "# This Mac", "workspace:app", "# air", "open:app", "parent:",
            ])
    }

    @Test func eachConnectedMachine_hasANewRow_andAHeadingOnlyWithSomethingToList() {
        let machines = WorkspacePickerList.machines(
            open: [], elsewhere: [], entries: [workspace("app")], listings: [:], configured: [], owners: [:],
            machines: [
                machine("air", workspaces: [workspace("site")]), machine("mini"),
            ])

        #expect(
            shape(WorkspacePickerList.list(machines, query: nil)) == [
                "# New", "new on:This Mac", "new on:air", "new on:mini", "add", "# This Mac", "workspace:app", "# air",
                "air:site",
            ])
        #expect(
            shape(WorkspacePickerList.list(machines, query: "air")) == ["new", "# air", "air:site"],
            "a machine's name keeps what is on it")
        #expect(!WorkspacePickerList.list(machines, query: "air").contains { $0.isContext })
    }

    @Test func machineOrder_neverFollowsTheQuery() {
        let machines = WorkspacePickerList.machines(
            open: [], elsewhere: [], entries: [workspace("my site")], listings: [:], configured: [], owners: [:],
            machines: [machine("air", workspaces: [workspace("site")])])

        #expect(
            shape(WorkspacePickerList.list(machines, query: "site"))
                == ["new", "# This Mac", "workspace:my site", "# air", "air:site"])
    }

    @Test func anOfflineMachine_listsItsOpenWorkspaces_withNoNewRow() {
        let listed = WorkspacePickerList.machines(
            open: [running("home", machine: "air")], elsewhere: [running("box", machine: "gone")], entries: [],
            listings: [:], configured: [], owners: [:], machines: [machine("air", opensWorkspaces: false)])

        #expect(
            shape(WorkspacePickerList.list(listed, query: nil)) == [
                "# New", "new on:This Mac", "add", "# air", "open:home", "# gone", "elsewhere:box",
            ])
    }

    @Test func aMachinesConfiguredWorkspace_isListedOnce_openOrClosed() {
        let machines = WorkspacePickerList.machines(
            open: [running("home", machine: "air")],
            elsewhere: [running("site", machine: "air", isConfigured: true)],
            entries: [], listings: [:], configured: [], owners: [:],
            machines: [machine("air", workspaces: [workspace("zeta"), workspace("site"), workspace("docs")])])

        #expect(
            shape(WorkspacePickerList.list(machines, query: nil)).drop { $0 != "# air" } == [
                "# air", "open:home", "elsewhere:site", "air:zeta", "air:docs",
            ])
    }

    @Test func aMachinesOpenWorkspace_standsForItsEntry_whateverTheURLsSayOfTheFolder() {
        let open = running(
            "site", folder: URL(fileURLWithPath: "/zenterm-remote/site", isDirectory: false), machine: "air",
            isConfigured: true)
        let entry = Workspace(
            title: "site", path: URL(fileURLWithPath: "/zenterm-remote/site", isDirectory: true), tabs: [], env: [:])
        let machines = WorkspacePickerList.machines(
            open: [open], elsewhere: [], entries: [], listings: [:], configured: [], owners: [:],
            machines: [machine("air", workspaces: [entry])])

        #expect(shape(WorkspacePickerList.list(machines, query: nil)).drop { $0 != "# air" } == ["# air", "open:site"])
    }

    @Test func aRenamedRemoteWorkspace_isFoundByItsConfiguredTitle() {
        let open = running(
            "api work", folder: URL(fileURLWithPath: "/zenterm-remote/site"), machine: "air", isConfigured: true)
        let entry = Workspace(
            title: "storefront", path: URL(fileURLWithPath: "/zenterm-remote/site"), tabs: [], env: [:])
        let machines = WorkspacePickerList.machines(
            open: [open], elsewhere: [], entries: [], listings: [:], configured: [], owners: [:],
            machines: [machine("air", workspaces: [entry])])

        let lines = shape(WorkspacePickerList.list(machines, query: "storefront"))

        #expect(lines.drop { $0 != "# air" } == ["# air", "open:api work"])
    }

    @Test func addWorkspace_showsInASearchOnlyWhenItMatches_rightUnderNewWorkspace() {
        let machines = WorkspacePickerList.machines(
            open: [], elsewhere: [], entries: [workspace("app")], listings: [:], configured: [], owners: [:])

        #expect(shape(WorkspacePickerList.list(machines, query: "add")) == ["new", "add"])
        #expect(shape(WorkspacePickerList.list(machines, query: "app")) == ["new", "# This Mac", "workspace:app"])
    }

    @Test func anOpenWorktree_isFoundByTheBranchItShows_itsFolderAndItsWorkspaceName() {
        var tree = running("app: old", folder: root.appendingPathComponent("folder-x"), isWorktree: true)
        tree.originName = "old"
        let row = WorkspacePickerList.Row.open(tree)

        #expect(
            WorkspacePickerList.names(of: row) { _ in "fix/login" } == [
                "fix/login", "fix/login", "folder-x", "app: old",
            ])
        #expect(WorkspacePickerList.title(of: tree, branch: nil) == "old", "until its branch is read")
        tree.pinnedName = "Login"
        #expect(
            WorkspacePickerList.names(of: .open(tree)) { _ in "fix/login" }
                == ["Login", "fix/login", "folder-x", "app: old"])
    }

    @Test func unopenedWorktrees_joinTheParentThatCanBeSelected_notItsLabel() {
        let app = workspace("app")
        let opened = worktree("opened", branch: "opened")
        let listings = [app.path: listing(opened, worktree("closed", branch: "closed"))]
        let machines = WorkspacePickerList.machines(
            open: [running("app", id: nil), running("opened", folder: opened.path, isWorktree: true)],
            elsewhere: [running("app")], entries: [app], listings: listings, configured: [app.path],
            owners: WorkspacePickerList.owners(among: [app], listings: listings))

        #expect(
            shape(WorkspacePickerList.list(machines, query: nil)).drop { $0 != "# This Mac" }
                == ["# This Mac", "parent:", "open:opened", "elsewhere:app"])
        #expect(
            shape(WorkspacePickerList.list(machines, query: nil).filter { $0.fold != nil }) == ["elsewhere:app"],
            "the fold is on the row Tab can reach")
    }

    @Test func closedWorktreesStartFolded_withTheirCount_andOpenOnesStayOutsideTheFold() {
        let (app, machines) = appWithOneOpenWorktree(closed: "fix-login", "misc")
        var folds = WorkspacePickerFolds()

        let folded = list(machines, query: nil, folds: &folds)

        #expect(shape(folded) == ["open:app", "open:opened"])
        #expect(
            folded.map(\.fold)
                == Array(
                    repeating: WorkspacePickerList.Fold(workspace: app.path, count: 2, isUnfolded: false), count: 2))

        folds.toggle(folded[0].fold!)
        #expect(
            shape(list(machines, query: nil, folds: &folds))
                == ["open:app", "open:opened", "worktree:fix-login", "worktree:misc"])
    }

    @Test func aQueryUnfoldsOnlyToTheWorktreesItMatches_andANameAloneLeavesTheFold() {
        let (_, machines) = appWithOneOpenWorktree(closed: "fix-login", "misc")
        var folds = WorkspacePickerFolds()

        let matched = list(machines, query: "login", folds: &folds)
        #expect(shape(matched) == ["open:app", "worktree:fix-login"])
        #expect(matched[0].fold?.count == 2, "the count is every closed worktree, not the matches")

        let named = list(machines, query: "app", folds: &folds)
        #expect(shape(named) == ["open:app", "open:opened"])
        folds.toggle(named[0].fold!)
        #expect(
            shape(list(machines, query: "app", folds: &folds))
                == ["open:app", "open:opened", "worktree:fix-login", "worktree:misc"])
    }

    @Test func aQueryMatchingTheWorkspaceAndAWorktree_unfoldsToTheMatch_andKeepsItsOpenWorktrees() {
        let (_, machines) = appWithOneOpenWorktree(closed: "app-fix", "misc")
        var folds = WorkspacePickerFolds()

        #expect(
            shape(list(machines, query: "app", folds: &folds)) == ["open:app", "open:opened", "worktree:app-fix"])
    }

    @Test func aFoldDuringAQuery_winsOverItsMatches_untilTheQueryChanges() {
        let (_, machines) = appWithOneOpenWorktree(closed: "fix-login", "misc")
        var folds = WorkspacePickerFolds()

        folds.toggle(list(machines, query: "login", folds: &folds)[0].fold!)
        #expect(shape(list(machines, query: "login", folds: &folds)) == ["open:app"])
        #expect(shape(list(machines, query: "logi", folds: &folds)) == ["open:app", "worktree:fix-login"])
        #expect(shape(list(machines, query: nil, folds: &folds)) == ["open:app", "open:opened"])
    }

    @Test func aFailedRead_leadsTheClosedWorktrees_andIsNotCounted() {
        let (app, machines) = appWithOneOpenWorktree(closed: "one", "two", read: .failed("no"))
        var folds = WorkspacePickerFolds()
        let folded = list(machines, query: nil, folds: &folds)
        #expect(shape(folded) == ["open:app", "open:opened"])
        #expect(folded.map(\.read) == [.failed("no"), nil], "only the workspace says so")

        folds.toggle(folded[0].fold!)
        let unfolded = list(machines, query: nil, folds: &folds)

        #expect(shape(unfolded) == ["open:app", "open:opened", "unread:app", "worktree:one", "worktree:two"])
        #expect(
            unfolded.map(\.fold)
                == Array(repeating: .init(workspace: app.path, count: 2, isUnfolded: true), count: 5))
    }

    @Test func aFailedReadWithNoWorktrees_canUnfold_andALoadingOneCannot() {
        var folds = WorkspacePickerFolds()
        let (app, failed) = appWithOneOpenWorktree(read: .retrying)
        let fold = list(failed, query: nil, folds: &folds)[0].fold
        #expect(fold == .init(workspace: app.path, count: nil, isUnfolded: false))
        folds.toggle(fold!)
        #expect(shape(list(failed, query: nil, folds: &folds)) == ["open:app", "open:opened", "unread:app"])

        let (_, loading) = appWithOneOpenWorktree(read: .loading)
        let lines = list(loading, query: nil, folds: &folds)
        #expect(lines.map(\.read) == [.loading, nil])
        #expect(lines.allSatisfy { $0.fold == nil })
    }

    @Test func aSearch_showsAFailedRead_onlyOnceItsWorkspaceIsUnfolded() {
        let (_, machines) = appWithOneOpenWorktree(closed: "fix-login", "misc", read: .failed("no"))
        var folds = WorkspacePickerFolds()

        #expect(shape(list(machines, query: "login", folds: &folds)) == ["open:app", "worktree:fix-login"])
        let named = list(machines, query: "app", folds: &folds)
        #expect(shape(named) == ["open:app", "open:opened"])
        folds.toggle(named[0].fold!)
        #expect(
            shape(list(machines, query: "app", folds: &folds))
                == ["open:app", "open:opened", "unread:app", "worktree:fix-login", "worktree:misc"])
    }

    @Test func aWorkspaceOpenInTwoWindows_saysItsReadOnce_andAnUnconfiguredOneNever() {
        let app = workspace("app")
        let other = root.appendingPathComponent("other", isDirectory: true).standardizedFileURL
        let machines = WorkspacePickerList.machines(
            open: [running("app"), running("other")], elsewhere: [running("app")], entries: [app], listings: [:],
            configured: [app.path], owners: [:], reads: [app.path: .loading, other: .loading])

        #expect(
            WorkspacePickerList.list(machines, query: nil).filter { $0.read != nil }.map { shape([$0]) } == [
                ["open:app"]
            ])
    }

    private func appWithOneOpenWorktree(
        closed: String..., read: WorkspacePickerWorktrees.Read? = nil
    ) -> (app: Workspace, machines: [WorkspacePickerList.MachineGroups]) {
        let app = workspace("app")
        let opened = worktree("opened", branch: "opened")
        let listings = [
            app.path: WorktreeListing(
                commonDir: root.appendingPathComponent("repo/.git"),
                worktrees: [opened] + closed.map { worktree($0, branch: $0) })
        ]
        return (
            app,
            WorkspacePickerList.machines(
                open: [running("app"), running("opened", folder: opened.path, isWorktree: true)], elsewhere: [],
                entries: [app], listings: listings, configured: [app.path],
                owners: WorkspacePickerList.owners(among: [app], listings: listings),
                reads: read.map { [app.path: $0] } ?? [:])
        )
    }

    // Only the rows under This Mac's heading.
    private func list(
        _ machines: [WorkspacePickerList.MachineGroups], query: String?, folds: inout WorkspacePickerFolds
    ) -> [WorkspacePickerList.Line] {
        folds.follow(query: query)
        let lines = WorkspacePickerList.list(machines, query: query, folds: folds)
        return Array(lines.drop { if case .header("This Mac") = $0.row { false } else { true } }.dropFirst())
    }

    private func machine(
        _ name: String, opensWorkspaces: Bool = true, workspaces: [Workspace] = []
    ) -> WorkspacePickerList.MachineEntries {
        WorkspacePickerList.MachineEntries(machine: name, opensWorkspaces: opensWorkspaces, workspaces: workspaces)
    }

    private func shape(_ lines: [WorkspacePickerList.Line]) -> [String] {
        lines.map { line in
            switch line.row {
            case .header(let title): return "# \(title)"
            case .newWorkspace: return "new"
            case .newOnMachine(let machine): return "new on:\(MachineWorkspaces.title(of: machine))"
            case .add: return "add"
            case .open(let running): return "open:\(running.name)"
            case .elsewhere(let running): return "elsewhere:\(running.name)"
            case .closedParent(_, let entry): return "parent:\(entry?.title ?? "")"
            case .workspace(let workspace): return "workspace:\(workspace.title)"
            case .worktree(let worktree, _): return "worktree:\(worktree.name)"
            case .unreadWorktrees(let workspace, _, _): return "unread:\(workspace.title)"
            case .machineWorkspace(let workspace, let machine): return "\(machine):\(workspace.title)"
            }
        }
    }

    private func workspace(_ title: String) -> Workspace {
        Workspace(
            title: title, path: root.appendingPathComponent(title, isDirectory: true).standardizedFileURL, tabs: [],
            env: [:])
    }

    private func worktree(_ folder: String, branch: String?, head: String = "0000000") -> Worktree {
        Worktree(
            path: root.appendingPathComponent("worktrees/\(folder)", isDirectory: true).standardizedFileURL,
            branch: branch, head: head, isLocked: false)
    }

    private func listing(_ worktrees: Worktree...) -> WorktreeListing {
        WorktreeListing(commonDir: root.appendingPathComponent("repo/.git"), worktrees: worktrees)
    }

    private func running(
        _ name: String, id: WorkspaceID? = WorkspaceID(raw: 1), folder: URL? = nil, isWorktree: Bool = false,
        machine: String? = nil, isConfigured: Bool = false
    ) -> RunningWorkspace {
        RunningWorkspace(
            window: 1, id: id, name: name, folder: folder ?? root.appendingPathComponent(name, isDirectory: true),
            isWorktree: isWorktree, removedWorktreeName: nil, machine: machine, isConfigured: isConfigured)
    }
}
