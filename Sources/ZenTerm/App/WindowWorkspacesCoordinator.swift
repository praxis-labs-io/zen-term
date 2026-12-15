import AppLog
import Foundation
import TerminalKit
import WorktreeKit

@MainActor
final class WindowWorkspacesCoordinator {
    private unowned let owner: WindowController

    init(owner: WindowController) {
        self.owner = owner
    }

    func openConfiguredWorkspace(_ ws: Workspace, origin: WorktreeOrigin? = nil) -> WorkspaceID {
        appendWorkspace(named: ws.title, at: ws.path, config: ws, origin: origin).id
    }

    func openUnconfiguredWorkspace(at folder: URL, named name: String? = nil) -> WorkspaceID {
        appendWorkspace(named: name, at: folder, config: nil).id
    }

    func openWorkspace(_ ws: Workspace, origin: WorktreeOrigin? = nil) {
        owner.closeModal()
        if let open = owner.controlCoordinator.configuredWorkspace(at: ws.path) {
            owner.activate(open.id)
            return
        }
        if owner.revealWorkspaceInAnotherWindow?(ws.path) == true { return }
        owner.activate(openConfiguredWorkspace(ws, origin: origin), transition: .instant)
    }

    // The home folder, not the focused pane's: a workspace is a place, and folder identity makes two on one folder collide.
    func newWorkspace(named name: String? = nil) {
        openWorkspace(on: owner.activeWorkspace.machineID, named: name, config: nil)
    }

    // This Mac's sidebar add button, which a form or confirmation in progress keeps out.
    func openWorkspaceOnThisMac() {
        guard !owner.forms.isConfirmOpen, owner.modal?.kind.isForm != true else { return }
        openWorkspace(on: nil, config: nil)
    }

    // A machine is asked for its home when its server has none; a switch or modal made while it answers keeps the screen.
    // `then` runs once the workspace shows, and not when that switch or modal kept the screen.
    func openWorkspace(
        on id: String?, named name: String? = nil, config: Workspace?, then: ((WorkspaceID) -> Void)? = nil
    ) {
        owner.closeModal()
        if let refusal = refusal(on: id) { return owner.showToast(refusal) }
        let askedFrom = (owner.activeWorkspace.id, owner.activeWorkspace.activeID)
        MachineWorkspaces.folder(of: config, on: id, among: owner.listMachines?() ?? []) { [weak self] folder in
            guard let self else { return }
            if let refusal = refusal(on: id) { return owner.showToast(refusal) }
            let opened = appendWorkspace(named: name ?? config?.title, at: folder, config: config, on: id).id
            let moved = (owner.activeWorkspace.id, owner.activeWorkspace.activeID) != askedFrom
            let covered = owner.modal != nil || owner.forms.pendingModal.kind != nil || owner.forms.isConfirmOpen
            guard !moved, !covered else { return }
            owner.activate(opened, transition: .instant)
            then?(opened)
        }
    }

    private func refusal(on id: String?) -> ToastContent? {
        MachineWorkspaces.refusal(
            on: id, among: owner.listMachines?() ?? [], newerLayout: owner.newerLayoutMachines?() ?? [])
    }

    func groupSeat(config: Workspace?, origin: WorktreeOrigin?, folder: URL, on machineID: String?) -> Int? {
        let group = config.map { _ in (origin?.parent.path ?? folder).standardizedFileURL.path }
        return group.flatMap { WorkspaceOrder.seat(joining: $0, on: machineID, among: owner.workspaces) }
    }

    private func appendWorkspace(
        named name: String?, at folder: URL, config: Workspace?, origin: WorktreeOrigin? = nil,
        on machineID: String? = nil
    ) -> WorkspaceController {
        Log.info("workspace opened", category: .workspace)
        let tabs = (0..<(config?.tabs.count ?? 1)).map { _ in owner.mintTabID() }
        let workspace = WorkspaceController(
            id: owner.mintWorkspaceID(), isConfigured: config != nil, name: name, folder: folder, firstTab: tabs[0],
            origin: origin, machineID: machineID, machineConfig: machineID.flatMap { _ in config },
            seat: groupSeat(config: config, origin: origin, folder: folder, on: machineID))
        owner.appendWorkspace(workspace)
        for (index, tab) in tabs.enumerated() {
            if index > 0 { workspace.append(tab) }
            owner.installController(id: tab, in: workspace, cwd: folder, config: config, tab: index)
        }
        if let config { workspace.select(tabs[config.focus.tab]) }
        owner.renderTabBar()
        return workspace
    }
}
