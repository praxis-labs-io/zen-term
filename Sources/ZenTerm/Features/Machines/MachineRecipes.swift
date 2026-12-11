import Foundation
import LayoutKit
import TerminalKit
import WorktreeKit

// Another machine's configured workspace restores before that machine connects, so its tabs take their recipes later.
enum MachineRecipes {
    nonisolated enum Wait: Equatable, Sendable {
        case connect
        // The read a drop orphans still answers, so only the read that matches its token is taken.
        case reading(UUID)
        // A read that failed tries again once the machine drops and connects again, never on every machine event.
        case reconnect
        // The server no longer lists the machine, so nothing waits for its file until it is listed again.
        case unlisted
    }

    typealias Load = (_ machine: TerminalKit.Machine, _ done: @escaping ([Workspace]?) -> Void) -> Void

    static func loading(through server: TerminalServer?) -> Load {
        { machine, done in
            MachineWorkspaces.configured(on: machine.name, among: [machine], through: server, then: done)
        }
    }

    static func take(into workspaces: [WorkspaceController], among machines: [TerminalKit.Machine], load: Load) {
        let connected = machines.filter { $0.state == .connected }
        let reachable = Set(connected.map(\.id))
        let listed = Set(machines.map(\.id))
        for workspace in workspaces where workspace.machineID.map({ !reachable.contains($0) }) == true {
            if workspace.machineID.map(listed.contains) == false, workspace.recipeWait != nil {
                workspace.recipeWait = .unlisted
                workspace.recipeReadEnded()
            } else if workspace.recipeWait.map({ $0 != .connect }) == true {
                workspace.recipeWait = .connect
            }
        }
        for machine in connected {
            let waiting = workspaces.filter {
                $0.machineID == machine.id && ($0.recipeWait == .connect || $0.recipeWait == .unlisted)
            }
            guard !waiting.isEmpty else { continue }
            let read = UUID()
            for workspace in waiting { workspace.recipeWait = .reading(read) }
            load(machine) { configs in
                for workspace in waiting where workspace.recipeWait == .reading(read) {
                    take(into: workspace, from: configs)
                }
            }
        }
    }

    // A file that no longer lists the workspace drops its recipes, as one on this Mac does.
    static func take(into workspace: WorkspaceController, from configs: [Workspace]?) {
        defer { workspace.recipeReadEnded() }
        guard let configs else {
            workspace.recipeWait = .reconnect
            return
        }
        workspace.recipeWait = nil
        let layout = workspace.layout { _ in nil }
        let config = LayoutRestore.config(of: layout, configs: configs, repoRoot: { _ in nil }).0
        workspace.machineConfig = config
        for tab in workspace.controllers {
            tab.workspaceEnv = config?.env ?? [:]
            let saved = tab.recipeTab
            let index = configured(saved, in: config)
            tab.takeRecipe(index.flatMap { config?.tabs[$0] }, at: index)
            if tab.recipeTab != saved { tab.onLayoutChanged?() }
        }
    }

    // A main pane whose program ended while its machine was offline stays, as one on this Mac does at launch, and reruns
    // the command that machine's workspaces file names for it, or starts a shell.
    static func rerun(
        tab key: UUID, of workspace: WorkspaceController
    ) -> (@MainActor (Int) async -> TerminalSurfaceConfig?)? {
        guard workspace.machineID != nil else { return nil }
        return { [weak workspace] token in
            guard let workspace, workspace.controllers.contains(where: { $0.key == key && $0.isMainPane(token: token) })
            else { return nil }
            await workspace.recipeRead(pane: token)
            guard let tab = workspace.controllers.first(where: { $0.key == key }) else { return nil }
            let config = workspace.machineConfig
            let command = configured(tab.recipeTab, in: config).flatMap { config?.tabs[$0].main }
            return tab.rerunningMainPane(token: token, command: command == "shell" ? nil : command)
                .map(PaneEnvironment.leavingThisMac)
        }
    }

    // The document's configured flag wins over the workspace's, since another Mac can unconfigure it after the read.
    static func recipe(
        of tab: LayoutDocument.Tab, in workspace: WorkspaceController, restored: LayoutRestore.RestoredWorkspace?
    ) -> (config: Workspace?, tab: Int?) {
        let isConfigured = restored?.isConfigured ?? workspace.isConfigured
        guard workspace.machineID != nil, isConfigured, workspace.recipeWait == nil else {
            return (restored?.config, restored?.recipeTab(of: tab))
        }
        let config = workspace.machineConfig
        return (config, configured(tab.recipe?.tab, in: config))
    }

    private static func configured(_ index: Int?, in config: Workspace?) -> Int? {
        index.flatMap { config?.tabs.indices.contains($0) == true ? $0 : nil }
    }
}
