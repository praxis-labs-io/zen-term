import ControlProtocol
import TabKit

extension ControlResponder {
    static let paneMoveNeeds =
        "pane.move needs one of: a toward (left, right, up or down), beside with a side, between two panes, "
        + "a layout_edge, a tab, new_tab, an edge (bottom or right), or scratch. A workspace goes with new_tab, and "
        + "a tab can go with a layout_edge, an edge or scratch."

    func movePaneToAContainer(_ request: ControlRequest) -> ControlReply {
        terminalOrPage(request).flatMap { window, _, token in
            destination(of: request, in: window).flatMap { destination in
                let following = request.args.focus == true
                let move = window.workspacesCoordinator.movePane(
                    token, to: destination, following: following, force: request.args.force == true)
                switch move {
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
                place.window === window
                    ? .success(
                        toScratch ? .scratch(of: place.id) : edge.map { .drawer($0, of: place.id) } ?? .tab(place.id))
                    : .failure(ControlError(.refused, "A pane cannot move to another window."))
            }
        }
        guard let address = request.args.workspace else { return .success(.newTab(in: nil)) }
        return workspace(address, for: request).flatMap { place in
            place.window === window
                ? .success(.newTab(in: place.id))
                : .failure(ControlError(.refused, "A pane cannot move to another window."))
        }
    }

    static func error(_ refusal: PaneMove.Refusal, moving token: Int) -> ControlError {
        if case .endsWork(let close) = refusal {
            return ControlError(.refused, "Pane \(token) did not move. \(refusal.message)", details: close.details)
        }
        let code: ControlErrorCode =
            switch refusal {
            case .float: .badRequest
            case .sameTab, .sameDrawer, .sameScratch, .onlyPane, .onlyPaneInLayout, .otherMachine, .offline,
                .focusMode, .endsWork:
                .refused
            case .noRoom, .notStarted: .failed
            case .gone: .notFound
            }
        return ControlError(code, "Pane \(token) did not move. \(refusal.message)")
    }
}
