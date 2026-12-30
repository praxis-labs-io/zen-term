import AppKit
import Foundation
import LayoutKit
import TabKit
import TerminalKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
final class MachineRecipesTests {
    private typealias Doc = LayoutDocument

    private final class StandInMachine {
        var file = "[App]\npath = /Users/drew/app\nright = lazygit\nbottom = htop\n"
        var failsNextRead = false
        var holdsReads = false
        private(set) var reads = 0
        private(set) var held: [([Workspace]?) -> Void] = []

        func load(_ machine: TerminalKit.Machine, _ done: @escaping ([Workspace]?) -> Void) {
            reads += 1
            #expect(machine.id == "1")
            if holdsReads { return held.append(done) }
            let read = failsNextRead ? nil : file
            failsNextRead = false
            Task { done(read.map { WorkspacesParser.parse($0, home: URL(fileURLWithPath: "/Users/drew")) }) }
        }

        func listed(_ state: TerminalKit.Machine.State, named name: String = "air") -> [TerminalKit.Machine] {
            [TerminalKit.Machine(id: "1", name: name, state: state)]
        }
    }

    private let air = StandInMachine()
    private var tabs: [TabController] = []
    private var layoutChanges = 0
    private var launches: [[String: String]] = []

    isolated deinit {
        for tab in tabs { tab.shutdown(by: .agent) }
    }

    private func tab(recipe: Int?) -> Doc.Tab {
        let pane = { (address: String) in Doc.Pane.leaf(Doc.Terminal(cwd: "/Users/drew/app", terminal: address)) }
        return Doc.Tab(
            key: UUID(), name: nil, panes: .split(axis: .vertical, ratio: 0.5, a: pane("air/t1"), b: pane("air/t2")),
            drawers: Doc.Drawers(), floats: [], recipe: recipe.map { Doc.Recipe(tab: $0, mainPane: 1) })
    }

    private func restored(_ tabs: [Doc.Tab]) throws -> WorkspaceController {
        let layout = Doc.Workspace(
            key: UUID(), folder: "/Users/drew/app", configured: true, name: nil, pinnedName: nil, worktree: nil,
            tabs: tabs)
        let restore = LayoutRestore(
            document: Doc(workspaces: []),
            elsewhere: [LayoutRestore.MachineWorkspaces(machineID: "1", name: "air", workspaces: [layout])], live: [],
            views: [], configs: [], repoRoot: { _ in nil })
        let restored = try #require(restore.windows.first?.workspaces.first)
        let ids = tabs.indices.map { TabID($0 + 1) }
        let workspace = WorkspaceController(
            id: WorkspaceID(raw: 1), isConfigured: restored.isConfigured, name: nil, folder: restored.folder,
            firstTab: ids[0], machineID: restored.machineID, key: layout.key, recipeWait: restored.recipeWait)
        for (id, tab) in zip(ids, restored.layout.tabs) {
            if id != ids[0] { workspace.append(id) }
            let controller = TabController(
                initialCWD: nil, restoring: tab.panes, mainPane: tab.recipe?.mainPane,
                makeSurface: { RecordingSurface() },
                startSurface: { [weak self] _, _, launch, _ in self?.launches.append(launch.environment) })
            controller.recipeTab = restored.recipeTab(of: tab)
            controller.onLayoutChanged = { [weak self] in self?.layoutChanges += 1 }
            self.tabs.append(controller)
            workspace.setController(controller, for: id)
        }
        return workspace
    }

    private func take(into workspace: WorkspaceController, _ state: TerminalKit.Machine.State) {
        MachineRecipes.take(into: [workspace], among: air.listed(state), load: air.load)
    }

    @Test func aRestoredWorkspaceKeepsItsDocumentsRecipe_andTakesItsCommandsOnceItsMachineConnects() async throws {
        let workspace = try restored([tab(recipe: 0), tab(recipe: 1), tab(recipe: nil)])
        let (configured, gone, plain) = (tabs[0], tabs[1], tabs[2])
        #expect(tabs.map(\.recipeTab) == [0, 1, nil], "a restore before connect dropped the document's recipe")
        #expect(
            configured.layout { _ in nil }.recipe == Doc.Recipe(tab: 0, mainPane: 1),
            "a restore then a save lost the pane the main command runs in")

        take(into: workspace, .connecting)
        #expect(air.reads == 0)
        #expect(configured.rightDrawerCommand == nil)

        take(into: workspace, .connected)
        take(into: workspace, .connected)
        await waitUntil("the recipe taken") { configured.rightDrawerCommand == "lazygit" }
        #expect(configured.bottomDrawerCommand == "htop")
        #expect(configured.layout { _ in nil }.recipe == Doc.Recipe(tab: 0, mainPane: 1))
        #expect(gone.recipeTab == nil, "a tab the file no longer configures keeps no recipe, as on this Mac")
        #expect(layoutChanges == 1, "only the tab whose recipe changed asks for a layout write")
        #expect(plain.recipeTab == nil && plain.rightDrawerCommand == nil)
        #expect(air.reads == 1, "a second connect while the file was read read it again")

        configured.rightDrawerCommand = nil
        take(into: workspace, .unreachable)
        take(into: workspace, .connected)
        #expect(air.reads == 1, "a reconnect took the recipe again")
        #expect(configured.rightDrawerCommand == nil)
    }

    @Test func aTabBuiltBeforeTheConnect_startsItsNewPaneDrawerAndFloatWithTheFilesEnvironment() async throws {
        air.file += "env = STAGE=dev\n"
        let workspace = try restored([tab(recipe: 0)])
        let built = tabs[0]
        built.view.frame = NSRect(x: 0, y: 0, width: 1600, height: 600)
        built.start()
        built.view.layoutSubtreeIfNeeded()
        let running = launches.count
        #expect(running == 2)

        take(into: workspace, .connected)
        await waitUntil("the recipe taken") { built.rightDrawerCommand == "lazygit" }
        built.split(.vertical)
        built.toggleDrawer(.right)
        _ = built.openFloatPane(running: nil, cwd: nil, in: NSSize(width: 800, height: 500))

        #expect(launches.count == running + 3, "taking the file started a pane already running again")
        #expect(launches.prefix(running).allSatisfy { $0["STAGE"] == nil })
        #expect(launches.dropFirst(running).map { $0["STAGE"] } == ["dev", "dev", "dev"])
    }

    @Test func aTabAnotherMacAddsAfterTheFileWasRead_takesTheFilesRecipeAndEnvironment() async throws {
        air.file += "env = STAGE=dev\n"
        let workspace = try restored([tab(recipe: 0)])
        let added = tab(recipe: 0)
        #expect(MachineRecipes.recipe(of: added, in: workspace, restored: nil).tab == nil)

        take(into: workspace, .connected)
        await waitUntil("the file read") { workspace.recipeWait == nil }
        let recipe = MachineRecipes.recipe(of: added, in: workspace, restored: nil)

        #expect(recipe.tab == 0)
        #expect(recipe.config?.tabs.first?.right == "lazygit")
        #expect(recipe.config?.env == ["STAGE": "dev"])
        #expect(
            MachineRecipes.recipe(of: tab(recipe: 1), in: workspace, restored: nil).tab == nil,
            "a recipe the file does not hold")

        let unconfigured = Doc.Workspace(
            key: workspace.key, folder: "/Users/drew/app", configured: false, name: nil, pinnedName: nil,
            worktree: nil, tabs: [added])
        let resolved = try #require(
            LayoutRestore(
                document: Doc(workspaces: []),
                elsewhere: [LayoutRestore.MachineWorkspaces(machineID: "1", name: "air", workspaces: [unconfigured])],
                live: [], views: [], configs: [], repoRoot: { _ in nil }
            ).windows.first?.workspaces.first)
        let dropped = MachineRecipes.recipe(of: added, in: workspace, restored: resolved)
        #expect(dropped.config == nil && dropped.tab == nil, "an unconfigured workspace kept the file's entry")
    }

    private func started(_ tab: TabController) -> [Int] {
        tab.view.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        tab.start()
        return launches.compactMap { $0[NavSocketServer.paneTokenKey].flatMap(Int.init) }
    }

    @Test func aMainPaneWhoseProgramEnded_rerunsTheFilesMainCommandOnceItIsRead_andNoOtherPaneDoes() async throws {
        air.file += "main = make serve\n"
        let workspace = try restored([tab(recipe: 0)])
        let tokens = started(tabs[0])
        let rerun = try #require(MachineRecipes.rerun(tab: tabs[0].key, of: workspace))
        let main = Task { await rerun(tokens[1]) }
        var otherAnswered = false
        let other = Task {
            defer { otherAnswered = true }
            return await rerun(tokens[0])
        }
        await waitUntil("a pane that runs no recipe command to answer before the file is read") { otherAnswered }

        take(into: workspace, .connected)

        let launch = try #require(await main.value, "the main pane did not rerun its recipe command")
        #expect(
            launch.args.contains { $0.contains("make serve") }, Comment(rawValue: launch.args.joined(separator: " ")))
        #expect(launch.restartsWhenLost)
        #expect(launch.environment[NavSocketServer.paneTokenKey] == "\(tokens[1])")
        #expect(await other.value == nil, "a pane that does not run the recipe's command reran it")
    }

    @Test func aMainPaneWithNoCommandToRerun_startsAShell_whenTheReadFailsOrItsMachineIsRemoved() async throws {
        let workspace = try restored([tab(recipe: 0)])
        let tokens = started(tabs[0])
        let rerun = try #require(MachineRecipes.rerun(tab: tabs[0].key, of: workspace))
        let failed = Task { await rerun(tokens[1]) }
        air.failsNextRead = true

        take(into: workspace, .connected)

        let shell = try #require(await failed.value, "the main pane closed instead of starting a shell")
        let plain = ShellLaunch.shell(cwd: nil)
        #expect(shell.command == plain.command && shell.args == plain.args, "the pane ran a command, not a shell")
        #expect(shell.environment[NavSocketServer.paneTokenKey] == "\(tokens[1])")
        take(into: workspace, .unreachable)
        var waiting = false
        var answered = false
        Task {
            waiting = true
            answered = await rerun(tokens[1]) != nil
        }
        await waitUntil("the pane to wait on the file") { waiting }
        MachineRecipes.take(into: [workspace], among: [], load: air.load)
        await waitUntil("a pane waiting on a machine no longer listed to start a shell") { answered }
        var late = false
        Task { late = await rerun(tokens[1]) != nil }
        await waitUntil("a pane that asks after its machine left the list to start a shell") { late }
        let local = WorkspaceController(
            id: WorkspaceID(raw: 2), isConfigured: true, name: nil, folder: URL(fileURLWithPath: "/a"),
            firstTab: TabID(9))
        #expect(MachineRecipes.rerun(tab: UUID(), of: local) == nil)
    }

    @Test func aClosedPane_stopsWaitingOnTheFile_andLeavesAnotherPaneWaiting() async throws {
        let workspace = try restored([tab(recipe: 0)])
        var waiting: Set<Int> = []
        var answered: [Int] = []
        for pane in [7, 8] {
            Task {
                waiting.insert(pane)
                await workspace.recipeRead(pane: pane)
                answered.append(pane)
            }
        }
        await waitUntil("both panes to wait on the file") { waiting.count == 2 }

        workspace.recipeReadEnded(panes: [7])
        await waitUntil("the closed pane's wait to end") { answered == [7] }
        await drained()
        #expect(answered == [7], "closing one pane ended another pane's wait")
        workspace.recipeReadEnded()
        await waitUntil("the workspace's other wait to end") { answered == [7, 8] }
    }

    private func drained() async {
        for _ in 0..<5 { await Task.yield() }
    }

    @Test func aFailedRead_triesAgainOnlyOnceTheMachineDropsAndConnectsAgain() async throws {
        let workspace = try restored([tab(recipe: 0)])
        air.failsNextRead = true

        take(into: workspace, .connected)
        await waitUntil("the read failed") { workspace.recipeWait == .reconnect }
        #expect(tabs[0].rightDrawerCommand == nil)
        #expect(tabs[0].recipeTab == 0, "a failed read dropped the document's recipe")

        take(into: workspace, .connected)
        #expect(air.reads == 1, "another machine event read the file again while the machine stayed connected")

        take(into: workspace, .unreachable)
        take(into: workspace, .connected)
        await waitUntil("the recipe taken") { tabs[0].rightDrawerCommand == "lazygit" }
        #expect(air.reads == 2)
        #expect(workspace.recipeWait == nil)
    }

    @Test func aMachineThatLeavesTheListAfterAFailedRead_readsOnceMoreWhenItReturnsConnected() async throws {
        let workspace = try restored([tab(recipe: 0)])
        air.failsNextRead = true
        take(into: workspace, .connected)
        await waitUntil("the read failed") { workspace.recipeWait == .reconnect }

        MachineRecipes.take(into: [workspace], among: [], load: air.load)
        take(into: workspace, .connected)
        await waitUntil("the recipe taken") { tabs[0].rightDrawerCommand == "lazygit" }
        #expect(air.reads == 2)
    }

    @Test func aMachineRenamedWhileTheAppWasClosed_stillGivesItsWorkspaceItsRecipe() async throws {
        let workspace = try restored([tab(recipe: 0)])

        MachineRecipes.take(into: [workspace], among: air.listed(.connected, named: "studio"), load: air.load)
        await waitUntil("the recipe taken") { tabs[0].rightDrawerCommand == "lazygit" }
        #expect(air.reads == 1)
    }

    @Test func aFileThatNoLongerListsTheWorkspace_dropsItsRecipes() async throws {
        let workspace = try restored([tab(recipe: 0)])
        air.file = "[Other]\npath = /Users/drew/other\nright = lazygit\n"

        take(into: workspace, .connected)
        await waitUntil("the file read") { workspace.recipeWait == nil }
        #expect(tabs[0].recipeTab == nil)
        #expect(tabs[0].rightDrawerCommand == nil)
        #expect(layoutChanges == 1, "the dropped recipe stays in the machine's layout until another change")
    }

    @Test func aDropWhileTheFileIsRead_readsItOnceMoreOnTheNextConnect() async throws {
        let workspace = try restored([tab(recipe: 0)])
        air.holdsReads = true
        take(into: workspace, .connected)
        #expect(air.reads == 1)

        take(into: workspace, .unreachable)
        air.held[0](nil)
        air.holdsReads = false
        take(into: workspace, .connected)
        await waitUntil("the recipe taken") { tabs[0].rightDrawerCommand == "lazygit" }
        #expect(air.reads == 2)

        air.held[0](nil)
        #expect(workspace.recipeWait == nil, "the read the drop orphaned overrode the one that answered")
        #expect(tabs[0].rightDrawerCommand == "lazygit")
    }

    @Test func aWorkspaceOnThisMac_neverWaits_andDropsARecipeItsConfigLost() throws {
        let local = LayoutRestore(
            document: Doc(workspaces: [
                Doc.Workspace(
                    key: UUID(), folder: "/a", configured: true, name: nil, pinnedName: nil, worktree: nil,
                    tabs: [tab(recipe: 0)])
            ]), live: [], views: [], configs: [], repoRoot: { _ in nil })
        let workspace = try #require(local.windows.first?.workspaces.first)

        #expect(workspace.recipeWait == nil)
        #expect(workspace.recipeTab(of: workspace.layout.tabs[0]) == nil, "a recipe its config no longer holds")
    }
}
