import ControlProtocol
import TabKit

extension ControlResponder {
    static let paneMoveNeeds =
        "pane.move needs one of: a toward (left, right, up or down), a tab, or new_tab. A workspace goes with new_tab."

    func movePaneToAnotherTab(_ request: ControlRequest) -> ControlReply {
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
        if let address = request.args.tab {
            return tab(address, for: request).flatMap { place in
                place.window === window
                    ? .success(.tab(place.id))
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
            case .drawer, .float: .badRequest
            case .sameTab, .onlyPane, .otherMachine, .offline, .focusMode, .endsWork: .refused
            case .noRoom, .notStarted: .failed
            case .gone: .notFound
            }
        return ControlError(code, "Pane \(token) did not move. \(refusal.message)")
    }
}
