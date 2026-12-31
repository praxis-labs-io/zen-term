// What a workspace, worktree or closed parent's row offers in its right-click menu.
enum SidebarRowAction {
    case newWorktree, rename, edit, showInFinder, copyPath, close, removeWorktree

    var title: String {
        switch self {
        case .newWorktree: "New Worktree…"
        case .rename: "Rename Workspace"
        case .edit: "Edit Workspace…"
        case .showInFinder: "Show in Finder"
        case .copyPath: "Copy Path"
        case .close: "Close Workspace"
        case .removeWorktree: "Remove Worktree…"
        }
    }

    // Rename and Close run on the active workspace from the keyboard, so only its menu names their shortcuts.
    func shortcut(isActive: Bool) -> RowMenu.Item.Shortcut? {
        switch self {
        case .newWorktree: .command(.command(.createWorktree))
        case .rename where isActive: .command(.command(.renameWorkspace))
        case .close where isActive: .command(.command(.closeWorkspace))
        case .rename, .close, .edit, .showInFinder, .copyPath, .removeWorktree: nil
        }
    }
}

extension SidebarRowItem {
    func menuItems(run: @escaping (SidebarRowAction, SidebarRowID) -> Void) -> [[RowMenu.Item]] {
        actions.map { group in
            group.map { action in
                RowMenu.Item(
                    title: action.title, shortcut: action.shortcut(isActive: isActive),
                    isDestructive: action == .removeWorktree
                ) { [id] in run(action, id) }
            }
        }
    }
}
