import Foundation
import WorktreeKit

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
    var number: Int?
    let isActive: Bool
    let isConfigured: Bool
    let isWorktreeRemoved: Bool
    // Nil is this Mac. Git reads this Mac's folders, so another machine's row shows no branch and makes no worktree.
    let machine: String?
    var isOffline = false
    var agentState: AttentionTone?

    func rowItem(isRepo: (URL) -> Bool = { GitRepoStatus.known($0, on: .thisMac) == true }) -> SidebarRowItem {
        let isHere = machine == nil
        switch kind {
        case .workspace:
            let isRepo = isHere && folder.map(isRepo) == true
            return SidebarRowItem(
                id: row, variant: isOffline ? .faint(.workspace) : .leading(.workspace), name: name, detail: nil,
                number: number,
                isActive: isActive, makesWorktrees: isConfigured && isRepo, agentState: agentState)
        case .worktree(let origin):
            return SidebarRowItem(
                id: row, variant: .nested(.workspaceWorktree, faint: isOffline),
                name: pinnedName ?? (isHere ? folder.flatMap { GitRepoStatus.branch($0, on: .thisMac) } : nil)
                    ?? origin.name,
                detail: isWorktreeRemoved ? WorktreeOrigin.removedDetail : nil, number: number,
                isActive: isActive, makesWorktrees: false, agentState: agentState)
        case .ghost:
            return SidebarRowItem(
                id: row, variant: .faint(.closedWorkspace), name: name, detail: nil, number: nil,
                isActive: false,
                makesWorktrees: isHere)
        }
    }
}
