import Foundation

// A sidebar row before it renders: what the workspace order and the open workspaces say about it.
struct SidebarEntry {
    enum Kind {
        case workspace
        case worktree(WorktreeOrigin)
        case ghost
    }

    let row: SidebarRowID
    let kind: Kind
    let name: String
    let pinnedName: String?
    let folder: URL?
    let number: Int?
    let isActive: Bool
    let isConfigured: Bool
    let isWorktreeRemoved: Bool

    func rowItem(isRepo: (URL) -> Bool = { GitRepoStatus.known($0, on: .thisMac) == true }) -> SidebarRowItem {
        let branch = folder.flatMap { GitRepoStatus.branch($0, on: .thisMac) }
        switch kind {
        case .workspace:
            let isRepo = folder.map(isRepo) == true
            return SidebarRowItem(
                id: row, variant: .leading(.workspace), name: name, detail: branch, number: number,
                isActive: isActive, makesWorktrees: isConfigured && isRepo)
        case .worktree(let origin):
            return SidebarRowItem(
                id: row, variant: .nested(.workspaceWorktree),
                name: pinnedName ?? branch ?? origin.name,
                detail: isWorktreeRemoved ? WorktreeOrigin.removedDetail : nil, number: number,
                isActive: isActive, makesWorktrees: false)
        case .ghost:
            return SidebarRowItem(
                id: row, variant: .faint(.closedWorkspace), name: name, detail: nil, number: nil,
                isActive: false,
                makesWorktrees: true)
        }
    }
}
