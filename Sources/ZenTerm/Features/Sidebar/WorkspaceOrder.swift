import Foundation

// The sidebar's order: groups by seat, a workspace leading its worktrees, each group in open order.
struct WorkspaceOrder {
    enum Entry: Equatable {
        case workspace(WorkspaceID)
        case worktree(WorkspaceID)
        case ghost(Workspace)
    }

    private enum GroupKey: Hashable {
        case folder(String)
        case alone(WorkspaceID)
    }

    let entries: [Entry]

    static func groupFolder(of workspace: WorkspaceController) -> String? {
        if let origin = workspace.origin { return origin.parent.path.standardizedFileURL.path }
        return workspace.isConfigured ? workspace.folder.standardizedFileURL.path : nil
    }

    init(_ workspaces: [WorkspaceController]) {
        var seats: [(key: GroupKey, seat: Int)] = []
        var leads: [GroupKey: WorkspaceID] = [:]
        var ghosts: [GroupKey: Workspace] = [:]
        var worktrees: [GroupKey: [WorkspaceID]] = [:]
        for workspace in workspaces where workspace.host == nil {
            let key: GroupKey
            if let origin = workspace.origin {
                key = .folder(origin.parent.path.standardizedFileURL.path)
                worktrees[key, default: []].append(workspace.id)
                if ghosts[key] == nil { ghosts[key] = origin.parent }
            } else {
                let folder = Self.groupFolder(of: workspace).map(GroupKey.folder)
                key = folder.flatMap { leads[$0] == nil ? $0 : nil } ?? .alone(workspace.id)
                leads[key] = workspace.id
            }
            if !seats.contains(where: { $0.key == key }) { seats.append((key, workspace.seat)) }
        }
        entries = seats.sorted { $0.seat < $1.seat }.flatMap { key, _ -> [Entry] in
            let lead = leads[key].map(Entry.workspace) ?? ghosts[key].map(Entry.ghost)
            return (lead.map { [$0] } ?? []) + (worktrees[key] ?? []).map(Entry.worktree)
        }
    }

    func position(of id: WorkspaceID) -> Int? { navigableWorkspaces.firstIndex(of: id) }

    // From no workspace, such as an SSH host's screen, the first step lands on the first or the last one.
    func stop(after current: WorkspaceID?, _ delta: Int) -> WorkspaceID? {
        let line = navigableWorkspaces
        guard delta != 0, !line.isEmpty else { return nil }
        guard let current, let start = line.firstIndex(of: current) else { return delta > 0 ? line.first : line.last }
        guard line.count > 1 else { return nil }
        return line[(start + (delta > 0 ? 1 : -1) + line.count) % line.count]
    }

    var navigableWorkspaces: [WorkspaceID] {
        entries.compactMap {
            switch $0 {
            case .workspace(let id), .worktree(let id): return id
            case .ghost: return nil
            }
        }
    }
}
