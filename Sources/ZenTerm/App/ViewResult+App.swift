import ControlProtocol

extension ViewResult {
    // Every window, or with `pane` the one window that shows it, holding only that pane.
    @MainActor static func answer(_ pane: ControlAddress.Pane?, in windows: [WindowController]) -> ControlReply {
        let views = windows.map { $0.listing().leavingTerminalFacts }
        guard let pane else { return .success(ViewResult(windows: views)) }
        let named: String
        let shows: (ListResult.Pane) -> Bool
        switch pane {
        case .token(let token): (named, shows) = ("\(token)", { $0.token == token })
        case .name(let address): (named, shows) = (address, { $0.address == address })
        }
        guard let shown = views.lazy.compactMap({ $0.showing(shows) }).first else {
            return .failure(ControlError(.notFound, "There is no pane \(named)."))
        }
        return .success(ViewResult(windows: [shown]))
    }
}

extension ViewResult.Window {
    // A pane's terminal answers what it runs and whose it is, so the view leaves those to it.
    fileprivate var leavingTerminalFacts: ViewResult.Window {
        mappingTabs { tab in
            tab.panes.map { pane in
                pane.address == nil ? pane : pane.overlaying(process: nil, name: nil, parent: nil, parentAddress: nil)
            }
        }
    }

    fileprivate func showing(_ shows: (ListResult.Pane) -> Bool) -> ViewResult.Window? {
        let shown = mappingTabs { $0.panes.filter(shows) }
        let workspaces = shown.workspaces.compactMap { workspace -> ViewResult.Workspace? in
            let tabs = workspace.tabs.filter { !$0.panes.isEmpty }
            return tabs.isEmpty ? nil : workspace.holding(tabs)
        }
        return workspaces.isEmpty ? nil : ViewResult.Window(id: id, key: key, workspaces: workspaces)
    }

    private func mappingTabs(_ panes: (ViewResult.Tab) -> [ListResult.Pane]) -> ViewResult.Window {
        ViewResult.Window(
            id: id, key: key,
            workspaces: workspaces.map { workspace in
                workspace.holding(
                    workspace.tabs.map {
                        ViewResult.Tab(key: $0.key, id: $0.id, title: $0.title, active: $0.active, panes: panes($0))
                    })
            })
    }
}

extension ViewResult.Workspace {
    fileprivate func holding(_ tabs: [ViewResult.Tab]) -> ViewResult.Workspace {
        ViewResult.Workspace(
            key: key, title: title, folder: folder, machine: machine, configured: configured, worktree: worktree,
            active: active, tabs: tabs)
    }
}

extension ListResult.Workspace {
    init(_ view: ViewResult.Workspace) {
        self.init(
            title: view.title, folder: view.folder, machine: view.machine, configured: view.configured,
            worktree: view.worktree, active: view.active,
            tabs: view.tabs.map { ListResult.Tab(id: $0.id, title: $0.title, active: $0.active, panes: $0.panes) })
    }
}
