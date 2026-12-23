import TabKit

extension WindowWorkspacesCoordinator {
    var floatMove: PaneFloatMove {
        PaneFloatMove(
            pane: { [owner] token in
                let page = owner.page(token: token).map { (tab: $0.tab, pane: $0.page) }
                guard let found = owner.pane(token: token) ?? page, let workspace = owner.workspace(of: found.tab)
                else { return nil }
                let machine = workspace.machineID.map(MachineNames.name)
                return PaneFloatMove.Pane(
                    isFloat: found.pane.location == .float, isPage: found.pane.page != nil,
                    parent: found.pane.record.parent, machine: machine,
                    offlineMachine: owner.offline.offlineState(workspace) == nil ? nil : machine)
            },
            parent: { [owner] token in
                let control = owner.controlCoordinator
                guard let (window, tab) = control.familyPlace(token: token) else { return nil }
                return PaneFloatMove.Parent(
                    tab: tab, machine: window.workspace(of: tab)?.machineID.map(MachineNames.name),
                    isInThisWindow: window === owner, hasAgent: control.agentPane(atOrAbove: token) != nil)
            })
    }

    // Holds the window while the server answers, since the coordinator does not own it.
    func movePaneToFloat(_ token: Int, following: Bool) async -> Result<TabID, PaneMove.Refusal> {
        let owner = owner
        guard let server = owner.terminalServer else { return .failure(.notStarted) }
        let moved = await floatMove.run(
            token, at: owner.pane(token: token)?.pane.surface.flatMap(server.address),
            endWithParent: { try await server.endWithParent($0) },
            endsAgain: {
                owner.updateRecord(pane: token) { $0.outlivesParent = false }
                owner.onLayoutChanged?()
            },
            move: { owner.didTearDown ? .failure(.gone) : movePane(token, to: .float, following: following) })
        return withExtendedLifetime(owner) { moved }
    }
}
