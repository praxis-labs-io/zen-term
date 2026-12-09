import Foundation

enum OrphanPlacement {
    case besidePane, itsTab, itsWorkspace, activeWorkspace, recoveredWorkspace, newWorkspace

    // Another machine's terminal takes its first workspace, so every Mac showing that machine picks the same one.
    @MainActor
    func workspace(
        for orphan: LayoutRestore.Orphan, among workspaces: [WorkspaceController], active: WorkspaceController?
    ) -> WorkspaceController? {
        let own = workspaces.filter { $0.machineID == orphan.machineID }
        switch self {
        case .besidePane, .itsTab, .newWorkspace: return nil
        case .itsWorkspace: return orphan.workspace.flatMap { key in own.first { $0.key == key } }
        case .activeWorkspace:
            guard orphan.machineID == nil else { return own.first }
            return own.first { $0 === active } ?? own.first
        case .recoveredWorkspace: return own.first(where: \.isRecovered)
        }
    }

    // Another machine's workspace needs the key `zen.workspace` gives, so every Mac makes the same one.
    func madeWorkspace(for orphan: LayoutRestore.Orphan) -> (name: String?, folder: URL, key: UUID)? {
        switch self {
        case .recoveredWorkspace:
            return (WorkspaceController.recoveredName, ShellLaunch.defaultCWD, WorkspaceController.recoveredKey)
        case .newWorkspace:
            guard let key = orphan.workspace ?? (orphan.machineID == nil ? UUID() : nil) else { return nil }
            let folder = orphan.terminal.cwd.map { URL(fileURLWithPath: $0, isDirectory: true) }
            return (orphan.title, folder ?? ShellLaunch.defaultCWD, key)
        case .besidePane, .itsTab, .itsWorkspace, .activeWorkspace: return nil
        }
    }
}
