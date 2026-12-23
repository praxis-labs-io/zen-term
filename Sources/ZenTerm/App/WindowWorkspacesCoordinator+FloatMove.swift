import Foundation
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
                    parent: found.pane.record.parent, outlivesParent: found.pane.record.outlivesParent,
                    machine: machine,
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
        let (floatMove, address) = (floatMove, owner.pane(token: token)?.pane.surface.flatMap(server.address))
        let moved = await floatMoves.run(token, following: following) { follows in
            await floatMove.run(
                token, at: address,
                on: PaneFloatMove.Server(
                    endWithParent: { try await server.endWithParent($0) },
                    outliveParent: { try await server.outliveParent($0) }),
                recordOutlives: { outlives in
                    owner.updateRecord(pane: token) { $0.outlivesParent = outlives }
                    owner.onLayoutChanged?()
                },
                move: { tab in
                    owner.didTearDown
                        ? .failure(.gone)
                        : owner.workspacesCoordinator.movePane(token, to: .float(over: tab), following: follows())
                })
        }
        return withExtendedLifetime(owner) { moved }
    }

    // A hidden tab's headers refresh when it shows. Async: an agent can end while its canvas is rebuilt.
    func liveAgentsChanged() {
        DispatchQueue.main.async { [weak owner] in
            guard let owner, !owner.didTearDown else { return }
            for window in owner.controlCoordinator.familyWindows { window.activeController?.refreshFloatControls() }
        }
    }
}
