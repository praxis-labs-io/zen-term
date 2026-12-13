import ControlProtocol
import Foundation
import ServerKit
import WorktreeKit

extension ViewResult {
    @MainActor static func answer(_ pane: ControlAddress.Pane?, in windows: [WindowController]) -> ControlReply {
        let server = ViewResult.Server(
            executable: ServerIdentity.currentExecutable.path, session: ServerIdentity.currentSession)
        let views = windows.map { $0.listing() }
        guard let pane else { return .success(ViewResult(windows: views, server: server)) }
        let named: String
        let shows: (ListResult.Pane) -> Bool
        switch pane {
        case .token(let token): (named, shows) = ("\(token)", { $0.token == token })
        case .name(let address): (named, shows) = (address, { $0.address == address })
        }
        guard let shown = views.lazy.compactMap({ $0.showing(shows) }).first else {
            return .failure(ControlError(.notFound, "There is no pane \(named)."))
        }
        return .success(ViewResult(windows: [shown], server: server))
    }
}

extension ViewResult.Window {
    fileprivate func showing(_ shows: (ListResult.Pane) -> Bool) -> ViewResult.Window? {
        let workspaces = workspaces.compactMap { workspace -> ViewResult.Workspace? in
            let tabs = workspace.tabs.compactMap { tab -> ViewResult.Tab? in
                let panes = tab.panes.filter(shows)
                return panes.isEmpty
                    ? nil
                    : ViewResult.Tab(
                        key: tab.key, id: tab.id, title: tab.title, active: tab.active, panes: panes,
                        environment: tab.environment, size: tab.size)
            }
            return tabs.isEmpty
                ? nil
                : ViewResult.Workspace(
                    key: workspace.key, title: workspace.title, folder: workspace.folder, machine: workspace.machine,
                    configured: workspace.configured, worktree: workspace.worktree, active: workspace.active, tabs: tabs
                )
        }
        return workspaces.isEmpty ? nil : ViewResult.Window(id: id, key: key, workspaces: workspaces)
    }
}

extension ListResult.Workspace {
    init(_ view: ViewResult.Workspace) {
        self.init(
            title: view.title, folder: view.folder, machine: view.machine, configured: view.configured,
            worktree: view.worktree, active: view.active,
            tabs: view.tabs.map {
                ListResult.Tab(id: $0.id, title: $0.title, active: $0.active, panes: $0.panes, size: $0.size)
            })
    }
}
