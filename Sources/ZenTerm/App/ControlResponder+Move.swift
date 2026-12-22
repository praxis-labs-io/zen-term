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
            guard place.window.workspacesCoordinator.moveWorkspace(place.id, by: step) else {
                let end = step < 0 ? "first" : "last"
                return .failure(
                    ControlError(.refused, "\(workspace.name) is already \(end) on \(machine ?? "this Mac")."))
            }
            return .success(Self.moved(workspace, in: place.window, machine: machine))
        }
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
