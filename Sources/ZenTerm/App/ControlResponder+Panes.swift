import AppLog
import ControlProtocol
import Foundation
import PaneKit
import TabKit
import TerminalKit

extension ControlResponder {
    func pane(_ address: ControlAddress.Pane?, for request: ControlRequest) -> Result<PanePlace, ControlError> {
        switch address {
        case .token(let token):
            guard let found = locate(pane: token) else {
                return .failure(ControlError(.notFound, "There is no pane \(token)."))
            }
            return .success(PanePlace(window: found.window, tab: found.tab, pane: found.pane))
        case .name(let name):
            let addressed = locate(paneShowing: name)
            if let parent = request.caller?.pane {
                if let own = locate(paneNamed: name, startedBy: parent) {
                    return PanePlace.named(name, own, unlessAddressing: addressed)
                }
            }
            let found = locate(paneNamed: name)
            guard found.count < 2 else {
                return .failure(ControlError(.ambiguous, "\(found.count) panes are named \(name)."))
            }
            guard let only = found.first ?? addressed else {
                return .failure(ControlError(.notFound, "There is no pane named \(name)."))
            }
            return PanePlace.named(name, only, unlessAddressing: addressed)
        case nil: break
        }
        return caller(request).flatMap { context in
            guard let tab = context.tab, let pane = context.pane ?? context.window.focusedPane(of: tab) else {
                return .failure(ControlError(.notFound, "No pane is open."))
            }
            return .success(PanePlace(window: context.window, tab: tab, pane: pane))
        }
    }

    func checkSplit(_ request: ControlRequest) -> ControlReply {
        guard let direction = request.args.dir else {
            return .failure(ControlError(.badRequest, "pane.can_split needs a dir, right or down."))
        }
        return pane(request.args.pane, for: request).flatMap { place in
            SplitRefusal.refusal(splitting: place, direction).map { .failure($0) } ?? .success(NoPayload())
        }
    }

    // zen started the terminal, labeled for its place, so this places it now and answers the pane that shows it.
    func placePane(_ request: ControlRequest, reply: @escaping (ControlReply) -> Void) {
        guard case .name(let address)? = request.args.pane else {
            return reply(.failure(ControlError(.badRequest, "pane.place needs the address of the terminal to place.")))
        }
        let answer = { [self] in
            guard let found = locate(paneShowing: address) else {
                return reply(.failure(ControlError(.refused, "No window here can show terminal \(address).")))
            }
            if request.args.focus == true {
                found.pane.surfaceID.map { found.window.focus($0, in: found.tab) }
                raise(found.window)
            }
            reply(.success(PaneResult(pane: found.pane.token)))
        }
        guard locate(paneShowing: address) == nil else { return answer() }
        placeTerminal(address, callerWindow(request), answer)
    }

    func focusPane(_ request: ControlRequest) -> ControlReply {
        pane(request.args.pane, for: request).map { place in
            place.pane.surfaceID.map { place.window.focus($0, in: place.tab) }
            raise(place.window)
            return NoPayload()
        }
    }

    func closePane(_ request: ControlRequest) -> ControlReply {
        pane(request.args.pane, for: request).flatMap { place in
            let token = place.pane.token
            if place.pane.drawer != nil {
                return .failure(ControlError(.badRequest, "Pane \(token) is a drawer, which pane.close leaves open."))
            }
            let byParent = request.caller?.pane.map { $0 == place.pane.record.parent } ?? false
            guard let stakes = place.window.closeStakes(pane: place.pane, in: place.tab, closedByItsParent: byParent)
            else {
                return .failure(ControlError(.notFound, "There is no pane \(token)."))
            }
            if stakes.needsForce, request.args.force != true {
                return .failure(stakes.refusal(closing: "pane \(token)"))
            }
            if request.args.dryRun != true { place.window.removePane(token, in: place.tab, by: .agent) }
            return .success(NoPayload())
        }
    }
}
