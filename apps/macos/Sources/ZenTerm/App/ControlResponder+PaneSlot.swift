import ControlProtocol
import PaneKit
import TabKit

extension ControlResponder {
    // `beside`, `between`, `swap` and `layout_edge`: a place in a tab's layout, as a drag of the pane's header picks one.
    func movePaneToASlot(_ request: ControlRequest) -> ControlReply {
        terminalOrPage(request).flatMap { window, own, token in
            landing(of: request, moving: token, from: own, in: window).flatMap { id, slot in
                guard let tab = window.controller(id) else {
                    return .failure(ControlError(.notFound, "Pane \(token) closed as it moved."))
                }
                let following = request.args.focus == true
                let found = window.pane(token: token) ?? window.page(token: token).map { ($0.tab, $0.page) }
                let route = PaneSlotRoute(
                    isZoomed: tab.isZoomed, location: found?.pane.location, staysInItsTab: id == own)
                switch route {
                case .focusMode: return .failure(Self.focusModeRefusal(moving: token))
                case .place: return place(token, at: slot, in: id, of: window, following: following)
                case .move: return move(token, to: id, at: slot, of: window, following: following)
                }
            }
        }
    }

    private func move(
        _ token: Int, to id: TabID, at slot: PaneSlot, of window: WindowController, following: Bool
    ) -> ControlReply {
        switch window.workspacesCoordinator.movePane(token, to: .tab(id), at: slot, following: following) {
        case .failure(let refusal): return .failure(Self.error(refusal, moving: token))
        case .success(let landed):
            guard let tab = window.controller(landed) else {
                return .failure(ControlError(.notFound, "Pane \(token) closed as it moved."))
            }
            if following { raise(window) }
            window.layOutUnmounted(tab)
            return .success(layout(of: tab, landed, in: window))
        }
    }

    private func place(
        _ token: Int, at slot: PaneSlot, in id: TabID, of window: WindowController, following: Bool
    ) -> ControlReply {
        guard let tab = window.controller(id) else {
            return .failure(ControlError(.notFound, "There is no pane \(token)."))
        }
        let workspace = window.workspace(of: id)
        if window.offline.offlineState(workspace) != nil, let machine = workspace?.machineID.map(MachineNames.name) {
            return .failure(ControlError(.refused, OfflineRefusal.message(machine)))
        }
        window.layOutUnmounted(tab)
        if let refusal = tab.place(pane: token, at: slot, focusing: following) {
            return .failure(Self.error(refusal, placing: token))
        }
        if following {
            TabPlace(window: window, id: id).focus(token: token)
            raise(window)
        }
        return .success(layout(of: tab, id, in: window))
    }

    // The tab the request names a place in, and that place.
    private func landing(
        of request: ControlRequest, moving token: Int, from own: TabID, in window: WindowController
    ) -> Result<(TabID, PaneSlot), ControlError> {
        let args = request.args
        if let edge = args.layoutEdge {
            guard let address = args.tab else { return .success((own, .rootEdge(Direction(edge)))) }
            return tab(address, for: request).flatMap { place in
                place.window === window
                    ? .success((place.id, .rootEdge(Direction(edge))))
                    : .failure(ControlError(.refused, "A pane cannot move to another window."))
            }
        }
        if let beside = args.beside, let side = args.side {
            return tiled(beside, for: request, in: window).flatMap { target in
                let slot = window.controller(target.tab)?.slot(beside: target.token, Direction(side))
                return slot.map { .success((target.tab, $0)) }
                    ?? .failure(PaneSlotRoute.notInALayout(target.token))
            }
        }
        if let other = args.swap {
            return tiled(other, for: request, in: window).flatMap { target in
                swapSlot(token, with: target, from: own, in: window).map { (own, $0) }
            }
        }
        let neighbors = args.between ?? []
        return tiled(neighbors[0], for: request, in: window).flatMap { first in
            tiled(neighbors[1], for: request, in: window).flatMap { second in
                guard first.tab == second.tab,
                    let slot = window.controller(first.tab)?.slot(between: first.token, and: second.token, for: token)
                else {
                    return .failure(PaneSlotRoute.notNeighbors(moving: token, first.token, second.token))
                }
                return .success((first.tab, slot))
            }
        }
    }

    private func swapSlot(
        _ token: Int, with target: (tab: TabID, token: Int), from own: TabID, in window: WindowController
    ) -> Result<PaneSlot, ControlError> {
        let moving = window.pane(token: token)?.pane ?? window.page(token: token)?.page
        if let refusal = PaneSlotRoute.refusal(
            swapping: token, location: moving?.location, with: target.token, sharesTab: target.tab == own)
        {
            return .failure(refusal)
        }
        return window.controller(own)?.slot(swapping: target.token).map { .success($0) }
            ?? .failure(PaneSlotRoute.notInALayout(target.token))
    }

    private func tiled(
        _ address: ControlAddress.Pane, for request: ControlRequest, in window: WindowController
    ) -> Result<(tab: TabID, token: Int), ControlError> {
        var args = request.args
        args.pane = address
        let target = ControlRequest(id: request.id, cmd: request.cmd, args: args, caller: request.caller)
        return terminalOrPage(target).flatMap { found, tab, token in
            let pane = found.pane(token: token)?.pane ?? found.page(token: token)?.page
            let refusal = PaneSlotRoute.refusal(
                against: token, location: pane?.location, sharesWindow: found === window)
            return refusal.map { .failure($0) } ?? .success((tab, token))
        }
    }

    static func focusModeRefusal(moving token: Int) -> ControlError {
        ControlError(.refused, "Pane \(token) did not move. \(PaneMove.Refusal.focusMode.message)")
    }

    static func error(_ refusal: PaneRearrangeRefusal, placing token: Int) -> ControlError {
        switch refusal {
        case .focusMode: focusModeRefusal(moving: token)
        case .nothingToChange: ControlError(.refused, "Pane \(token) is already in that place.")
        case .tooSmall: error(refusal, .moveLeft, pane: token, verb: ControlCommand.paneMove.rawValue)
        case .drawer, .float: ControlError(.badRequest, "Pane \(token) is not in its tab's layout.")
        }
    }
}

extension Direction {
    init(_ side: PaneSide) {
        switch side {
        case .left: self = .left
        case .right: self = .right
        case .up: self = .up
        case .down: self = .down
        }
    }
}
