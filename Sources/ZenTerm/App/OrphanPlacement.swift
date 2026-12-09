enum OrphanPlacement {
    case besidePane, itsTab, itsWorkspace, activeWorkspace, recoveredWorkspace

    // A workspace of the terminal's own machine, never another's, for a placement that opens a tab.
    @MainActor
    func workspace(
        for orphan: LayoutRestore.Orphan, among workspaces: [WorkspaceController], active: WorkspaceController?
    ) -> WorkspaceController? {
        let own = workspaces.filter { $0.machineID == orphan.machineID }
        switch self {
        case .besidePane, .itsTab: return nil
        case .itsWorkspace: return orphan.workspace.flatMap { key in own.first { $0.key == key } }
        case .activeWorkspace: return own.first { $0 === active } ?? own.first
        case .recoveredWorkspace: return own.first(where: \.isRecovered)
        }
    }
}
