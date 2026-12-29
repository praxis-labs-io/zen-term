import Foundation

enum OrphanPlacement {
    case besidePane, itsTab, itsWorkspace, activeWorkspace, recoveredWorkspace, newWorkspaceWhereAsked, newWorkspace

    @MainActor
    func workspace(
        for orphan: LayoutRestore.Orphan, among workspaces: [WorkspaceController], active: WorkspaceController?
    ) -> WorkspaceController? {
        let own = workspaces.filter { $0.machineID == orphan.machineID }
        switch self {
        case .besidePane, .itsTab, .newWorkspaceWhereAsked, .newWorkspace: return nil
        case .itsWorkspace: return orphan.workspace.flatMap { key in own.first { $0.key == key } }
        case .activeWorkspace: return own.first { $0 === active } ?? own.first
        case .recoveredWorkspace: return own.first(where: \.isRecovered)
        }
    }

    // A float joins its tab on any machine, as a helper started on another machine opens under its parent.
    @MainActor
    func admits(_ workspace: WorkspaceController, for orphan: LayoutRestore.Orphan) -> Bool {
        (self == .itsTab && orphan.placement == .float) || workspace.machineID == orphan.machineID
    }

    // Another machine's workspace needs the key `zen.workspace` gives, so every Mac makes the same one. `open` is the
    // keys of the window's workspaces.
    func madeWorkspace(
        for orphan: LayoutRestore.Orphan, among open: Set<UUID>
    ) -> (name: String?, folder: URL, key: UUID)? {
        switch self {
        case .recoveredWorkspace:
            return (WorkspaceController.recoveredName, ShellLaunch.defaultCWD, WorkspaceController.recoveredKey)
        case .newWorkspaceWhereAsked:
            guard let asking = orphan.openedFrom, open.contains(asking) else { return nil }
            return Self.newWorkspace.madeWorkspace(for: orphan, among: open)
        case .newWorkspace:
            guard let key = orphan.workspace ?? (orphan.machineID == nil ? UUID() : nil) else { return nil }
            let folder = orphan.terminal.cwd.map { URL(fileURLWithPath: $0, isDirectory: true) }
            return (orphan.title, folder ?? ShellLaunch.defaultCWD, key)
        case .besidePane, .itsTab, .itsWorkspace, .activeWorkspace: return nil
        }
    }

    // Only this Mac's orphan rehashes a colliding key; another machine's keeps zen.tab so every Mac converges.
    static func tabKey(for orphan: LayoutRestore.Orphan, in keys: Set<UUID>) -> UUID {
        guard let tab = orphan.tab else { return UUID() }
        guard orphan.machineID == nil, keys.contains(tab) else { return tab }
        let distinct = LayoutRestore.Orphan.reopenedKey(of: tab, for: orphan.terminal.terminal)
        return keys.contains(distinct) ? UUID() : distinct
    }
}
