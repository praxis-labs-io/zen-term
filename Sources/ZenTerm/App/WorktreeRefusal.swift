import ControlProtocol

// zen's worktree verbs run git on this Mac, so another machine's workspace never names its checkout.
@MainActor
enum WorktreeRefusal {
    static func of(_ place: WorkspacePlace) -> ControlError? {
        machine(place.window.runningWorkspaces().first { $0.id == place.id })
    }

    static func machine(_ workspace: RunningWorkspace?) -> ControlError? {
        guard let workspace, let machine = workspace.machine else { return nil }
        return ControlError(.refused, "\(workspace.name) is on \(machine). zen makes worktrees on this Mac only.")
    }
}
