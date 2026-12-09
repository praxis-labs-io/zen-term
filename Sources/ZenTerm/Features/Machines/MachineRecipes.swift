import Foundation
import TerminalKit

// Another machine's configured workspace restores before that machine connects, so its tabs take their recipes later.
enum MachineRecipes {
    nonisolated enum Wait: Equatable, Sendable {
        case connect
        case reading
        // A read that failed tries again once the machine drops and connects again, never on every machine event.
        case reconnect
    }

    typealias Load = (_ machine: TerminalKit.Machine, _ done: @escaping ([Workspace]?) -> Void) -> Void

    static func loading(through server: TerminalServer?) -> Load {
        { machine, done in
            MachineWorkspaces.configured(on: machine.name, among: [machine], through: server, then: done)
        }
    }

    static func take(into workspaces: [WorkspaceController], among machines: [TerminalKit.Machine], load: Load) {
        for machine in machines {
            let on = workspaces.filter { $0.machine == machine.name }
            guard machine.state == .connected else {
                for workspace in on where workspace.recipeWait == .reconnect { workspace.recipeWait = .connect }
                continue
            }
            let waiting = on.filter { $0.recipeWait == .connect }
            guard !waiting.isEmpty else { continue }
            for workspace in waiting { workspace.recipeWait = .reading }
            load(machine) { configs in
                for workspace in waiting { take(into: workspace, from: configs) }
            }
        }
    }

    // A file that no longer lists the workspace drops its recipes, as one on this Mac does.
    static func take(into workspace: WorkspaceController, from configs: [Workspace]?) {
        guard let configs else {
            workspace.recipeWait = .reconnect
            return
        }
        workspace.recipeWait = nil
        let layout = workspace.layout { _ in nil }
        let config = LayoutRestore.config(of: layout, configs: configs, repoRoot: { _ in nil }).0
        for tab in workspace.controllers {
            let index = tab.recipeTab.flatMap { config?.tabs.indices.contains($0) == true ? $0 : nil }
            tab.takeRecipe(index.flatMap { config?.tabs[$0] }, at: index)
        }
    }
}
