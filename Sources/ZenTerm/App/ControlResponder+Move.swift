import ControlProtocol
import TabKit

extension ControlResponder {
    func moveWorkspace(_ request: ControlRequest) -> ControlReply {
        guard let step = request.args.step, step != 0 else {
            return .failure(ControlError(.badRequest, "workspace.move needs a step: 1 is one place down, -1 one up."))
        }
        return workspace(request.args.workspace, for: request).flatMap { place in
            guard let workspace = place.window.workspace(id: place.id) else {
                return .failure(ControlError(.notFound, "That workspace is gone."))
            }
            let machine = workspace.machineID.map(MachineNames.name)
            if let machine, place.window.offline.offlineState(workspace) != nil {
                return .failure(ControlError(.refused, OfflineRefusal.message(machine)))
            }
            guard place.window.workspacesCoordinator.moveWorkspace(.workspace(place.id), by: step) else {
                let end = step < 0 ? "first" : "last"
                let among =
                    workspace.origin.map { "among the worktrees of \($0.parent.title)" }
                    ?? "on \(machine ?? "this Mac")"
                return .failure(ControlError(.refused, "\(workspace.name) is already \(end) \(among)."))
            }
            return .success(Self.moved(workspace, in: place.window, machine: machine))
        }
    }

    func moveTab(_ request: ControlRequest) -> ControlReply {
        let step = request.args.step
        guard (step == nil) != (request.args.workspace == nil), step != 0 else {
            return .failure(
                ControlError(
                    .badRequest, "tab.move needs one of: a step, where 1 is one place right, or a workspace."))
        }
        return tab(request.args.tab, for: request).flatMap { place in
            guard let source = place.window.workspaceID(of: place.id).flatMap(place.window.workspace(id:)) else {
                return .failure(ControlError(.notFound, "That tab is gone."))
            }
            if let machine = source.machineID.map(MachineNames.name),
                place.window.offline.offlineState(source) != nil
            {
                return .failure(ControlError(.refused, OfflineRefusal.message(machine)))
            }
            let destination =
                step.map { Self.stepping(place, by: $0, in: source) }
                ?? sending(place, from: source, for: request)
            return destination.map { destination in
                if request.args.focus == true {
                    place.window.reveal(place.id)
                    raise(place.window)
                }
                return Self.moved(to: destination, in: place.window)
            }
        }
    }

    private static func stepping(
        _ place: TabPlace, by step: Int, in workspace: WorkspaceController
    ) -> Result<WorkspaceController, ControlError> {
        guard place.window.workspacesCoordinator.stepTab(place.id, by: step) else {
            let end = step < 0 ? "first" : "last"
            return .failure(ControlError(.refused, "That tab is already \(end) in \(workspace.name)."))
        }
        return .success(workspace)
    }

    private func sending(
        _ place: TabPlace, from source: WorkspaceController, for request: ControlRequest
    ) -> Result<WorkspaceController, ControlError> {
        workspace(request.args.workspace, for: request).flatMap { found in
            if let error = Self.tabMoveRefusal(
                sameWindow: found.window === place.window, sameWorkspace: false,
                sourceMachine: source.machineID, targetName: "", targetMachine: source.machineID)
            {
                return .failure(error)
            }
            guard let target = found.window.workspace(id: found.id) else {
                return .failure(ControlError(.notFound, "That workspace is gone."))
            }
            if let error = Self.tabMoveRefusal(
                sameWindow: true, sameWorkspace: target === source, sourceMachine: source.machineID,
                targetName: target.name, targetMachine: target.machineID)
            {
                return .failure(error)
            }
            place.window.workspacesCoordinator.moveTab(
                place.id, to: target.id, following: request.args.focus == true)
            return .success(target)
        }
    }

    static func tabMoveRefusal(
        sameWindow: Bool, sameWorkspace: Bool, sourceMachine: String?, targetName: String, targetMachine: String?
    ) -> ControlError? {
        guard sameWindow else { return ControlError(.refused, "A tab cannot move to another window.") }
        guard !sameWorkspace else { return ControlError(.refused, "That tab is already in \(targetName).") }
        guard targetMachine == sourceMachine else {
            let machine = targetMachine.map { MachineNames.name($0) } ?? "this Mac"
            return ControlError(.refused, "\(targetName) is on \(machine), and a tab cannot move to another machine.")
        }
        return nil
    }

    private static func moved(to workspace: WorkspaceController, in window: WindowController) -> TabMoveResult {
        TabMoveResult(
            window: ControlAddress.window(window.windowID), workspace: workspace.name, folder: workspace.folder.path,
            tabs: workspace.tabIDs.map {
                TabMoveResult.Entry(
                    id: ControlAddress.tab(window: window.windowID, tab: $0.raw), title: window.title(of: $0))
            })
    }

    private static func moved(
        _ workspace: WorkspaceController, in window: WindowController, machine: String?
    ) -> WorkspaceMoveResult {
        let section = window.order.sections.first { $0.machine == workspace.machineID }
        return WorkspaceMoveResult(
            window: ControlAddress.window(window.windowID), machine: machine,
            workspaces: (section?.entries ?? []).compactMap(\.workspaceID).compactMap(window.workspace(id:)).map {
                WorkspaceMoveResult.Entry(
                    title: $0.name, folder: $0.folder.path,
                    worktree: $0.origin.map { ListResult.Worktree(name: $0.name, parent: $0.parent.path.path) })
            })
    }
}
