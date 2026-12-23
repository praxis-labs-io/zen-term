import ControlProtocol

// The path `pane.move` takes to a place in a tab's layout, and the panes it refuses to place or place against.
enum PaneSlotRoute: Equatable {
    case focusMode
    case place
    case move

    init(isZoomed: Bool, location: PaneHandle.Location?, staysInItsTab: Bool) {
        if isZoomed, location != .float {
            self = .focusMode
        } else {
            self = staysInItsTab && location == .tree ? .place : .move
        }
    }

    static func refusal(against token: Int, location: PaneHandle.Location?, sharesWindow: Bool) -> ControlError? {
        guard sharesWindow else { return ControlError(.refused, "A pane cannot move to another window.") }
        return location == .tree ? nil : notInALayout(token)
    }

    static func refusal(
        swapping token: Int, location: PaneHandle.Location?, with target: Int, sharesTab: Bool
    ) -> ControlError? {
        guard location == .tree else { return notInALayout(token) }
        guard !sharesTab else { return nil }
        return ControlError(
            .refused,
            "Pane \(token) did not move. Pane \(target) is in another tab, and two panes swap only inside one.")
    }

    static func notNeighbors(moving token: Int, _ first: Int, _ second: Int) -> ControlError {
        ControlError(
            .refused, "Pane \(token) did not move. Panes \(first) and \(second) are not neighbors in a row or column.")
    }

    static func notInALayout(_ token: Int) -> ControlError {
        ControlError(.badRequest, "Pane \(token) is not in a tab's layout, so nothing can be placed against it.")
    }
}
