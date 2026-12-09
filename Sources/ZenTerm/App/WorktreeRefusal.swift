import ControlProtocol

// zen's worktree verbs run git on this Mac, so a remote host's or another machine's workspace never names their checkout.
@MainActor
enum WorktreeRefusal {
    static func of(_ place: WorkspacePlace) -> ControlError? {
        if let host = place.window.host(of: place.id) { return Self.host(ControlAddress.hostPrefix + host.alias) }
        return machine(place.window.runningWorkspaces().first { $0.id == place.id })
    }

    static func host(_ address: String) -> ControlError {
        ControlError(.refused, "\(address) is a remote host. Worktrees are made from a configured workspace.")
    }

    static func machine(_ workspace: RunningWorkspace?) -> ControlError? {
        guard let workspace, let machine = workspace.machine else { return nil }
        return ControlError(.refused, "\(workspace.name) is on \(machine). zen makes worktrees on this Mac only.")
    }
}
