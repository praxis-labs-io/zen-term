import Foundation
import TerminalKit

// A configured workspace on another machine restores before the machine connects, so its tabs take their recipes
// from the machine's own workspaces file once it does, and only once.
enum MachineRecipes {
    static func take(
        into workspaces: [WorkspaceController], among machines: [TerminalKit.Machine],
        through read: MachineWorkspaces.FileRead?
    ) {
        guard let read else { return }
        for machine in machines where machine.state == .connected {
            let waiting = workspaces.filter { $0.awaitsRecipe && $0.machine == machine.name }
            guard !waiting.isEmpty else { continue }
            for workspace in waiting { workspace.awaitsRecipe = false }
            MachineWorkspaces.configured(on: machine.name, among: machines, through: read) { configs in
                for workspace in waiting { take(into: workspace, from: configs) }
            }
        }
    }

    // A file that could not be read, or no longer lists the workspace, leaves it waiting for the next connect.
    static func take(into workspace: WorkspaceController, from configs: [Workspace]) {
        let layout = workspace.layout { _ in nil }
        guard let config = LayoutRestore.config(of: layout, configs: configs, repoRoot: { _ in nil }).0 else {
            workspace.awaitsRecipe = true
            return
        }
        for tab in workspace.controllers {
            let index = tab.recipeTab.flatMap { config.tabs.indices.contains($0) ? $0 : nil }
            tab.takeRecipe(index.map { config.tabs[$0] }, at: index)
        }
    }
}
