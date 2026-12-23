import Foundation
import TabKit

struct LayoutClosePlan: Equatable {
    struct Tab: Equatable {
        let id: TabID
        let key: UUID?
    }

    struct Workspace: Equatable {
        let id: WorkspaceID
        let key: UUID
        let tabs: [Tab]
        let activeTab: TabID?
    }

    struct WorkspaceAction: Equatable {
        let workspace: WorkspaceID
        // The showing tab goes last, so a workspace that closes never shows its other tabs on the way.
        let removeTabs: [TabID]
        let closesWorkspace: Bool
        let tabOrder: [UUID]
    }

    let workspaces: [WorkspaceAction]
    let showsActiveTab: Bool

    init(
        open: [Workspace], listed: [UUID: [UUID]], showingWorkspace: WorkspaceID, shownTab: TabID?,
        movedTabs: Set<TabID>
    ) {
        var actions: [WorkspaceAction] = []
        var showingCloses = false
        for workspace in open {
            let keys = listed[workspace.key] ?? []
            let keeping = Set(keys)
            let gone = workspace.tabs.filter { tab in tab.key.map { !keeping.contains($0) } ?? true }.map(\.id)
            let removeTabs = gone.filter { $0 != workspace.activeTab } + gone.filter { $0 == workspace.activeTab }
            let closesWorkspace = removeTabs.count == workspace.tabs.count
            if closesWorkspace, workspace.id == showingWorkspace { showingCloses = true }
            actions.append(
                WorkspaceAction(
                    workspace: workspace.id, removeTabs: removeTabs, closesWorkspace: closesWorkspace, tabOrder: keys))
        }
        workspaces = actions
        showsActiveTab = !showingCloses && shownTab.map(movedTabs.contains) == true
    }
}
