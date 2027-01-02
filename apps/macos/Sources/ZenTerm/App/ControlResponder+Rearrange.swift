import ControlProtocol
import PaneKit
import TabKit

import func ZenTermCore.focusModeVerb

extension ControlResponder {
    func movePane(_ request: ControlRequest, reply: @escaping (ControlReply) -> Void) {
        let args = request.args
        let isToAContainer = args.edge != nil || args.scratch == true || args.tab != nil && args.layoutEdge == nil
        let ways = [
            args.toward != nil, args.beside != nil, args.between != nil, args.swap != nil, args.layoutEdge != nil,
            isToAContainer, args.newTab == true, args.float == true,
        ]
        guard ways.filter({ $0 }).count == 1, args.edge == nil || args.scratch != true,
            args.tab == nil || isToAContainer || args.layoutEdge != nil, (args.beside == nil) == (args.side == nil),
            args.between.map({ $0.count == 2 }) != false, args.workspace == nil || args.newTab == true
        else { return reply(.failure(ControlError(.badRequest, Self.paneMoveNeeds))) }
        let namesAPlace = args.beside != nil || args.between != nil || args.swap != nil || args.layoutEdge != nil
        if namesAPlace { return reply(movePaneToASlot(request)) }
        if args.float == true { return movePaneToFloat(request, reply: reply) }
        guard let side = args.toward else { return reply(movePaneToAContainer(request)) }
        reply(rearrange(PaneRearrangement(moving: side), for: request))
    }

    func arrangePanes(_ request: ControlRequest) -> ControlReply {
        guard let arrangement = request.args.arrangement else {
            let names = PaneArrangement.allCases.map(\.rawValue).joined(separator: ", ")
            return .failure(ControlError(.badRequest, "pane.arrange needs an arrangement: \(names)."))
        }
        return rearrange(PaneRearrangement(arrangement), for: request)
    }

    private func rearrange(_ change: PaneRearrangement, for request: ControlRequest) -> ControlReply {
        terminalOrPage(request).flatMap { window, id, token in
            guard let tab = window.controller(id) else {
                return .failure(ControlError(.notFound, "There is no pane \(token)."))
            }
            let workspace = window.workspace(of: id)
            if window.offline.offlineState(workspace) != nil, let machine = workspace?.machineID.map(MachineNames.name)
            {
                return .failure(ControlError(.refused, OfflineRefusal.message(machine)))
            }
            window.layOutUnmounted(tab)
            let isInScratch = window.floats.scratch(in: id)?.token == token
            if let refusal = isInScratch ? .float : tab.rearrange(change, pane: token) {
                return .failure(Self.error(refusal, change, pane: token, verb: request.cmd.rawValue))
            }
            if request.args.focus == true { _ = pages.focusPageIfAddressed(request) ?? focusPane(request) }
            return .success(layout(of: tab, id, in: window))
        }
    }

    func layout(of tab: TabController, _ id: TabID, in window: WindowController) -> PaneLayoutResult {
        PaneLayoutResult(
            tab: ControlAddress.tab(window: window.windowID, tab: id.raw), size: tab.geometry().size,
            panes: tab.tiledFrames.map { token, frame in
                PaneBoundsResult(
                    pane: token, address: window.pane(token: token)?.pane.surface.flatMap(terminalAddress),
                    bounds: PaneGeometry.bounds(of: frame))
            })
    }

    static func error(
        _ refusal: PaneRearrangeRefusal, _ change: PaneRearrangement, pane token: Int, verb: String
    ) -> ControlError {
        switch refusal {
        case .drawer: ControlError(.badRequest, "Pane \(token) is a drawer, which \(verb) does not change.")
        case .float: ControlError(.badRequest, "Pane \(token) is a float, which \(verb) does not change.")
        case .focusMode: ControlError(.refused, inFocusMode(change, pane: token))
        case .nothingToChange: ControlError(.refused, nothingToChange(change, pane: token))
        case .tooSmall:
            ControlError(
                .failed,
                "The panes don't fit that way. Each needs \(Int(PaneFloor.width)) pt of width and "
                    + "\(Int(PaneFloor.height)) pt of height.")
        }
    }

    private static func inFocusMode(_ change: PaneRearrangement, pane token: Int) -> String {
        let exit = focusModeVerb(command: change.command).map { " Exit Focus Mode to \($0)." } ?? ""
        return "Pane \(token)'s tab is in Focus Mode.\(exit)"
    }

    private static func nothingToChange(_ change: PaneRearrangement, pane token: Int) -> String {
        switch change {
        case .moveLeft: "Pane \(token) is already at the left edge of its tab."
        case .moveRight: "Pane \(token) is already at the right edge of its tab."
        case .moveUp: "Pane \(token) is already at the top edge of its tab."
        case .moveDown: "Pane \(token) is already at the bottom edge of its tab."
        case .flipVertical: "Pane \(token) is not in a column."
        case .flipHorizontal: "Pane \(token) is not in a row."
        case .equalize, .equalizeAll: "Pane \(token) is the only pane in its tab's layout."
        }
    }
}

extension PaneRearrangement {
    init(moving side: PaneSide) {
        switch side {
        case .left: self = .moveLeft
        case .right: self = .moveRight
        case .up: self = .moveUp
        case .down: self = .moveDown
        }
    }

    init(_ arrangement: PaneArrangement) {
        switch arrangement {
        case .flipVertical: self = .flipVertical
        case .flipHorizontal: self = .flipHorizontal
        case .equalize: self = .equalize
        case .equalizeAll: self = .equalizeAll
        }
    }
}
