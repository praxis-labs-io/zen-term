import Foundation
import Testing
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

    @Test func aNamedHostIsFoundByItsNameAndItsAlias() {
        let saved = GeneralConfig.current
        defer { GeneralConfig.setCurrentForTesting(saved) }
        var config = saved
        config.sshHosts = [SSHHostEntry(alias: "prod-box", name: "Production")]
        GeneralConfig.setCurrentForTesting(config)
        let row = WorkspacePickerList.Row.host(SSHHostID(alias: "prod-box"))

        #expect(WorkspacePickerList.names(of: row) == ["Production", "prod-box"])
        #expect(WorkspacePickerList.isNamed(row, "production"))
        #expect(WorkspacePickerList.isNamed(row, "prod-box"))
    }

    @Test func theActionRowsAndAnUnconfiguredParentMatchNoQuery() {
        let ghost = running("app", id: nil)
        for row in [WorkspacePickerList.Row.newWorkspace, .add, .closedParent(ghost, entry: nil)] {
            #expect(WorkspacePickerList.names(of: row).isEmpty)
            #expect(WorkspacePickerList.score(row, "app") == nil)
            #expect(!WorkspacePickerList.isNamed(row, "app"))
        }
    }

    @Test func aClosedParentIsNamedByItsConfiguredTitle_notTheRunningName() {
        let row = WorkspacePickerList.Row.closedParent(running("old-name", id: nil), entry: workspace("Renamed"))

        #expect(WorkspacePickerList.names(of: row) == ["Renamed"])
    }

    @Test func withNoQuery_theListIsEveryGroupInOrder_thenAdd() {
        let entries = [workspace("gamma"), workspace("alpha")]
        let groups = WorkspacePickerList.groups(
            open: [running("alpha")], elsewhere: [], entries: entries, hosts: [SSHHostID(alias: "box")],
            listings: [:], configured: [], owners: [:])

        #expect(
            shape(WorkspacePickerList.list(groups, query: nil)) == ["open:alpha", "workspace:gamma", "host:box", "add"])
    }

    @Test func withAQuery_newWorkspaceLeads_andAnOpenMatchStaysAboveABetterClosedOne() {
        let entries = [workspace("apple"), workspace("app")]
        let groups = WorkspacePickerList.groups(
            open: [running("apple")], elsewhere: [], entries: entries, hosts: [], listings: [:], configured: [],
            owners: [:])

        #expect(
            shape(WorkspacePickerList.list(groups, query: "app")) == ["new", "open:apple", "workspace:app", "add"])
    }

    @Test func closedWorkspacesThatScoreTheSame_sortByTitle() {
        let entries = [workspace("web-b"), workspace("web-a")]
        let groups = WorkspacePickerList.groups(
            open: [], elsewhere: [], entries: entries, hosts: [], listings: [:], configured: [], owners: [:])

        #expect(
            shape(WorkspacePickerList.list(groups, query: "web"))
                == ["new", "workspace:web-a", "workspace:web-b", "add"])
    }

    @Test func aQueryMatchingOnlyAWorktree_keepsItUnderItsParent() {
        let app = workspace("app")
        let other = workspace("other")
        let listings = [app.path: listing(worktree("feature-x", branch: "fix/login"), worktree("misc", branch: "misc"))]
        let groups = WorkspacePickerList.groups(
            open: [], elsewhere: [], entries: [other, app], hosts: [], listings: listings, configured: [app.path],
            owners: WorkspacePickerList.owners(among: [other, app], listings: listings))

        #expect(
            shape(WorkspacePickerList.list(groups, query: "login"))
                == ["new", "workspace:app", "worktree:fix/login", "add"])
    }

    @Test func twoWorkspacesOfOneRepo_listItsWorktreesOnce_underTheFirst() {
        let first = workspace("first")
        let second = workspace("second")
        let shared = listing(worktree("feature-x", branch: "feature-x"))
        let listings = [first.path: shared, second.path: shared]
        let owners = WorkspacePickerList.owners(among: [first, second], listings: listings)
        let groups = WorkspacePickerList.groups(
            open: [], elsewhere: [], entries: [first, second], hosts: [], listings: listings,
            configured: [first.path, second.path], owners: owners)

        #expect(
            shape(WorkspacePickerList.list(groups, query: nil))
                == ["workspace:first", "worktree:feature-x", "workspace:second", "add"])
    }

    @Test func anOpenWorkspacesUnopenedWorktree_joinsItsOpenGroup_andAnOpenOneIsNotRepeated() {
        let app = workspace("app")
        let opened = worktree("opened", branch: "opened")
        let closed = worktree("closed", branch: "closed")
        let listings = [app.path: listing(opened, closed)]
        let groups = WorkspacePickerList.groups(
            open: [running("app"), running("opened", folder: opened.path, isWorktree: true)], elsewhere: [],
            entries: [app], hosts: [], listings: listings, configured: [app.path],
            owners: WorkspacePickerList.owners(among: [app], listings: listings))

        #expect(groups.map(\.placement) == [.here])
        #expect(shape(groups[0].rows) == ["open:app", "open:opened", "worktree:closed"])
    }

    @Test func anOpenWorktreeWhoseParentIsClosed_leadsWithAClosedParentThatOpensIt() {
        let app = workspace("app")
        let ghost = running("app", id: nil)
        let groups = WorkspacePickerList.groups(
            open: [ghost, running("wt", folder: root.appendingPathComponent("wt"), isWorktree: true)],
            elsewhere: [], entries: [app], hosts: [], listings: [:], configured: [app.path], owners: [:])

        #expect(shape(WorkspacePickerList.list(groups, query: nil)) == ["parent:app", "open:wt", "add"])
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

        let groups = WorkspacePickerList.groups(
            open: [onAir], elsewhere: [ghostOnAir], entries: [app], hosts: [], listings: [:], configured: [app.path],
            owners: [:])

        #expect(shape(WorkspacePickerList.list(groups, query: nil)) == ["workspace:app", "add"])
    }

    @Test func eachMachine_listsANewWorkspaceRow_thenItsConfiguredWorkspaces_afterThisMacs() {
        let groups = WorkspacePickerList.groups(
            open: [], elsewhere: [], entries: [workspace("app")], hosts: [], listings: [:], configured: [],
            owners: [:],
            machines: [
                WorkspacePickerList.MachineEntries(machine: "air", workspaces: [workspace("site")]),
                WorkspacePickerList.MachineEntries(machine: "mini", workspaces: []),
            ])

        #expect(
            shape(WorkspacePickerList.list(groups, query: nil)) == [
                "workspace:app", "new on:air", "air:site", "new on:mini", "add",
            ])
        #expect(shape(WorkspacePickerList.list(groups, query: "air")) == ["new", "new on:air", "air:site", "add"])
        #expect(!WorkspacePickerList.isNamed(.newOnMachine("air"), "air"))
    }

    @Test func anOpenWorkspaceOnAMachine_listsUnderIt_unlessAConfiguredRowStandsForIt() {
        var home = running("home")
        home.machine = "air"
        var site = running("site", id: WorkspaceID(raw: 2))
        site.machine = "air"
        site.isConfigured = true
        var elsewhere = running("box", id: WorkspaceID(raw: 3))
        elsewhere.machine = "air"

        let groups = WorkspacePickerList.groups(
            open: [home, site], elsewhere: [elsewhere], entries: [], hosts: [], listings: [:], configured: [],
            owners: [:],
            machines: [WorkspacePickerList.MachineEntries(machine: "air", workspaces: [workspace("site")])])

        #expect(
            shape(WorkspacePickerList.list(groups, query: nil)) == [
                "new on:air", "air:site", "air:open:home", "air:elsewhere:box", "add",
            ])
    }

    private func shape(_ rows: [WorkspacePickerList.Row]) -> [String] {
        rows.map { row in
            switch row {
            case .newWorkspace: return "new"
            case .add: return "add"
            case .open(let running): return "open:\(running.name)"
            case .elsewhere(let running): return "elsewhere:\(running.name)"
            case .closedParent(_, let entry): return "parent:\(entry?.title ?? "")"
            case .workspace(let workspace): return "workspace:\(workspace.title)"
            case .worktree(let worktree, _): return "worktree:\(worktree.name)"
            case .host(let host): return "host:\(host.alias)"
            case .newOnMachine(let machine): return "new on:\(machine)"
            case .machineWorkspace(let workspace, let machine): return "\(machine):\(workspace.title)"
            case .machineOpen(let running, let isHere):
                return "\(running.machine ?? ""):\(isHere ? "open" : "elsewhere"):\(running.name)"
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
        _ name: String, id: WorkspaceID? = WorkspaceID(raw: 1), folder: URL? = nil, isWorktree: Bool = false
    ) -> RunningWorkspace {
        RunningWorkspace(
            window: 1, id: id, name: name, folder: folder ?? root.appendingPathComponent(name, isDirectory: true),
            isWorktree: isWorktree, removedWorktreeName: nil)
    }
}
