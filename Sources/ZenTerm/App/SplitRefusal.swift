import ControlProtocol
import Foundation

// Why a pane does not split, in the words both pane.split and pane.can_split answer, so the two never drift apart.
@MainActor
enum SplitRefusal {
    static func refusal(splitting place: PanePlace, _ direction: PaneDirection) -> ControlError? {
        let token = place.pane.token
        switch place.pane.location {
        case .drawer: return ControlError(.badRequest, "Pane \(token) is a drawer, and a drawer does not split.")
        case .float: return ControlError(.badRequest, "Pane \(token) is a float, and a float does not split.")
        case .tree: break
        }
        return place.window.splitRefusal(token, in: place.tab, axis: direction.axis).map {
            refusal(of: $0, splitting: token)
        }
    }

    static func refusal(of result: PaneSplitResult?, splitting token: Int) -> ControlError {
        switch result {
        case .focusMode?: ControlError(.refused, "Pane \(token)'s tab is in Focus Mode. Exit Focus Mode to split.")
        case .tooSmall?: ControlError(.failed, "Pane \(token) is too small to split.")
        case .opened?, nil: ControlError(.notFound, "There is no pane \(token).")
        }
    }
}
