import Foundation
import TabKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
final class MachineRecipesTests {
    private typealias Doc = LayoutDocument

    private final class StandInMachine {
        var file = "[App]\npath = /Users/drew/app\nright = lazygit\nbottom = htop\n"
        var failsNextRead = false
        private(set) var reads = 0

        func load(_ machine: TerminalKit.Machine, _ done: @escaping ([Workspace]?) -> Void) {
            reads += 1
            #expect(machine.name == "air")
            let read = failsNextRead ? nil : file
            failsNextRead = false
            Task { done(read.map { WorkspacesParser.parse($0, home: URL(fileURLWithPath: "/Users/drew")) }) }
        }

        func listed(_ state: TerminalKit.Machine.State) -> [TerminalKit.Machine] {
            [TerminalKit.Machine(id: "1", name: "air", state: state)]
        }
    }

    private let air = StandInMachine()
    private var tabs: [TabController] = []

    isolated deinit {
        for tab in tabs { tab.shutdown() }
    }

    private func tab(recipe: Int?) -> Doc.Tab {
        Doc.Tab(
            key: UUID(), name: nil, panes: .leaf(Doc.Terminal(cwd: "/Users/drew/app", terminal: "air/t1")),
            drawers: Doc.Drawers(), floats: [], recipe: recipe.map { Doc.Recipe(tab: $0, mainPane: 0) })
    }

    private func restored(_ tabs: [Doc.Tab]) throws -> WorkspaceController {
        let layout = Doc.Workspace(
            key: UUID(), folder: "/Users/drew/app", configured: true, name: nil, pinnedName: nil, worktree: nil,
            tabs: tabs)
        let restore = LayoutRestore(
            document: Doc(workspaces: []),
            elsewhere: [LayoutRestore.MachineWorkspaces(machine: "air", workspaces: [layout])], live: [],
            views: [], configs: [], repoRoot: { _ in nil })
        let restored = try #require(restore.windows.first?.workspaces.first)
        let ids = tabs.indices.map { TabID($0 + 1) }
        let workspace = WorkspaceController(
            id: WorkspaceID(raw: 1), isConfigured: restored.isConfigured, name: nil, folder: restored.folder,
            firstTab: ids[0], machine: restored.machine, key: layout.key, recipeWait: restored.recipeWait)
        for (id, tab) in zip(ids, restored.layout.tabs) {
            if id != ids[0] { workspace.append(id) }
            let controller = TabController(
                initialCWD: nil, makeSurface: { RecordingSurface() }, startSurface: { _, _, _ in })
            controller.recipeTab = restored.recipeTab(of: tab)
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

        take(into: workspace, .connecting)
        #expect(air.reads == 0)
        #expect(configured.rightDrawerCommand == nil)

        take(into: workspace, .connected)
        take(into: workspace, .connected)
        await waitUntil("the recipe taken") { configured.rightDrawerCommand == "lazygit" }
        #expect(configured.bottomDrawerCommand == "htop")
        #expect(configured.layout { _ in nil }.recipe?.tab == 0)
        #expect(gone.recipeTab == nil, "a tab the file no longer configures keeps no recipe, as on this Mac")
        #expect(plain.recipeTab == nil && plain.rightDrawerCommand == nil)
        #expect(air.reads == 1, "a second connect while the file was read read it again")

        configured.rightDrawerCommand = nil
        take(into: workspace, .unreachable)
        take(into: workspace, .connected)
        #expect(air.reads == 1, "a reconnect took the recipe again")
        #expect(configured.rightDrawerCommand == nil)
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

    @Test func aFileThatNoLongerListsTheWorkspace_dropsItsRecipes() async throws {
        let workspace = try restored([tab(recipe: 0)])
        air.file = "[Other]\npath = /Users/drew/other\nright = lazygit\n"

        take(into: workspace, .connected)
        await waitUntil("the file read") { workspace.recipeWait == nil }
        #expect(tabs[0].recipeTab == nil)
        #expect(tabs[0].rightDrawerCommand == nil)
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
