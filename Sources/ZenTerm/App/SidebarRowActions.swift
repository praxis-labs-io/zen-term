import AppKit
import TabKit

// Runs what a sidebar row's menu offers on the row it was opened from, whichever workspace is active.
@MainActor
struct SidebarRowActions {
    unowned let owner: WindowController

    func run(_ action: SidebarRowAction, on row: SidebarRowID) {
        switch action {
        case .newWorktree: owner.forms.createWorktreeFromSidebar(row)
        case .rename: workspace(row).map { owner.openRenameWorkspace($0.id) }
        case .edit: place(of: row).map { owner.forms.editWorkspace(at: $0.folder, named: $0.title) }
        case .showInFinder: place(of: row).map { NSWorkspace.shared.activateFileViewerSelecting([$0.folder]) }
        case .copyPath: place(of: row).map { copy($0.folder.path) }
        case .close: workspace(row).map { owner.requestCloseWorkspace(id: $0.id) }
        case .removeWorktree: removeWorktree(row)
        }
    }

    private func workspace(_ row: SidebarRowID) -> WorkspaceController? {
        guard case .workspace(let id) = row else { return nil }
        return owner.workspace(id: id)
    }

    // Named by the workspaces file's title, which a rename leaves alone.
    private func place(of row: SidebarRowID) -> (folder: URL, title: String)? {
        switch row {
        case .workspace: workspace(row).map { ($0.folder, $0.givenName) }
        case .ghost(let path, let machine):
            owner.workspacesCoordinator.ghostParent(at: path, on: machine).map { ($0.path, $0.title) }
        }
    }

    private func copy(_ path: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(path, forType: .string)
    }

    // The read takes a moment, and a card opened meanwhile keeps the screen.
    private func removeWorktree(_ row: SidebarRowID) {
        guard let origin = workspace(row)?.worktreeOnThisMac else { return }
        owner.closeModal()
        guard !owner.worktreeRemovals.isRemoving(origin.path) else {
            return owner.showToast(WorktreeToasts.alreadyRemoving(name: origin.name))
        }
        WorktreeRemovalRequest(owner: owner).ask(toRemove: origin) { [weak owner] prompt, remove in
            guard let owner, !owner.forms.hasCard else { return }
            owner.forms.presentConfirm(prompt, onConfirm: remove)
        }
    }
}
