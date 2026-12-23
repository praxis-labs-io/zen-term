import ControlProtocol
import TabKit

extension ControlResponder {
    static let paneMoveNeeds =
        "pane.move needs one of: a toward (left, right, up or down), beside with a side, between two panes, swap, "
        + "a layout_edge, a tab, new_tab, an edge (bottom or right), scratch, or float. A workspace goes with new_tab, and "
        + "a tab can go with a layout_edge, an edge or scratch."

    func movePaneToAContainer(_ request: ControlRequest) -> ControlReply {
        terminalOrPage(request).flatMap { window, _, token in
            destination(of: request, in: window).flatMap { destination in
                let following = request.args.focus == true
                return answer(
                    window.workspacesCoordinator.movePane(token, to: destination, following: following),
                    moving: token, in: window, following: following)
            }
        }
    }

    func movePaneToFloat(_ request: ControlRequest, reply: @escaping (ControlReply) -> Void) {
        switch terminalOrPage(request) {
        case .failure(let error): reply(.failure(error))
        case .success(let (window, _, token)):
            let following = request.args.focus == true
            Task {
                let moved = await window.workspacesCoordinator.movePaneToFloat(token, following: following)
                reply(answer(moved, moving: token, in: window, following: following))
            }
        }
    }

    private func answer(
        _ moved: Result<TabID, PaneMove.Refusal>, moving token: Int, in window: WindowController, following: Bool
    ) -> ControlReply {
        switch moved {
        case .failure(let refusal): return .failure(Self.error(refusal, moving: token))
        case .success(let id):
            guard let tab = window.controller(id) else {
                return .failure(ControlError(.notFound, "Pane \(token) closed as it moved."))
            }
            if following { raise(window) }
            window.layOutUnmounted(tab)
            return .success(layout(of: tab, id, in: window))
        }
    }

    private func destination(
        of request: ControlRequest, in window: WindowController
    ) -> Result<PaneMove.Destination, ControlError> {
        let edge = request.args.edge.map { DrawerEdge($0) }
        let toScratch = request.args.scratch == true
        if let edge, request.args.tab == nil { return .success(.drawer(edge, of: nil)) }
        if toScratch, request.args.tab == nil { return .success(.scratch(of: nil)) }
        if let address = request.args.tab {
            return tab(address, for: request).flatMap { place in
                Self.paneDestination(
                    tab: (place.id, place.window === window), workspace: nil, edge: edge, scratch: toScratch)
            }
        }
        guard let address = request.args.workspace else { return .success(.newTab(in: nil)) }
        return workspace(address, for: request).flatMap { place in
            Self.paneDestination(
                tab: nil, workspace: (place.id, place.window === window), edge: edge, scratch: toScratch)
        }
    }

    static func paneDestination(
        tab: (id: TabID, sameWindow: Bool)?, workspace: (id: WorkspaceID, sameWindow: Bool)?,
        edge: DrawerEdge?, scratch: Bool
    ) -> Result<PaneMove.Destination, ControlError> {
        if let tab {
            guard tab.sameWindow else {
                return .failure(ControlError(.refused, "A pane cannot move to another window."))
            }
            return .success(scratch ? .scratch(of: tab.id) : edge.map { .drawer($0, of: tab.id) } ?? .tab(tab.id))
        }
        if let workspace {
            guard workspace.sameWindow else {
                return .failure(ControlError(.refused, "A pane cannot move to another window."))
            }
            return .success(.newTab(in: workspace.id))
        }
        if let edge { return .success(.drawer(edge, of: nil)) }
        if scratch { return .success(.scratch(of: nil)) }
        return .success(.newTab(in: nil))
    }

    static func error(_ refusal: PaneMove.Refusal, moving token: Int) -> ControlError {
        ControlError(code(of: refusal), "Pane \(token) did not move. \(refusal.message)")
    }

    private static func code(of refusal: PaneMove.Refusal) -> ControlErrorCode {
        switch refusal {
        case .float, .page: .badRequest
        case .sameTab, .sameDrawer, .sameScratch, .onlyPane, .otherMachine, .offline,
            .focusMode, .noParent, .parentClosed, .parentAgentEnded, .otherWindow, .serverNeedsUpdate:
            .refused
        case .noRoom, .notStarted, .serverFailed, .serverUnconfirmed: .failed
        case .endsWithParentNow(let refusal): code(of: refusal)
        case .gone: .notFound
        }
    }
}
