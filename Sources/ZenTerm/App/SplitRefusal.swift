import ControlProtocol
import Foundation
import PaneKit

// Why a pane does not split, in the words pane.can_split answers.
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
            refusal(of: $0, splitting: token, axis: direction.axis)
        }
    }

    private static func refusal(of result: PaneSplitResult?, splitting token: Int, axis: SplitAxis) -> ControlError {
        switch result {
        case .focusMode?: ControlError(.refused, "Pane \(token)'s tab is in Focus Mode. Exit Focus Mode to split.")
        case .tooSmall?: ControlError(.failed, tooSmall(token, axis))
        case .opened?, nil: ControlError(.notFound, "There is no pane \(token).")
        }
    }

    private static func tooSmall(_ token: Int, _ axis: SplitAxis) -> String {
        let floor = Int(PaneFloor.extent(on: axis))
        return switch axis {
        case .vertical: "Pane \(token) is too narrow to split right. Each of the two panes needs \(floor) pt of width."
        case .horizontal: "Pane \(token) is too short to split down. Each of the two panes needs \(floor) pt of height."
        }
    }
}
