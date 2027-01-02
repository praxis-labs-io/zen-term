import ControlProtocol

extension ControlResponder {
    func dockPane(_ request: ControlRequest, reply: @escaping (ControlReply) -> Void) {
        let place: PanePlace
        switch pane(request.args.pane, for: request) {
        case .failure(let error): return reply(.failure(error))
        case .success(let found): place = found
        }
        let token = place.pane.token
        let address = place.pane.surface.flatMap(terminalAddress)
        Task {
            if let refusal = await place.window.controlCoordinator.dockFloat(token, in: place.tab) {
                return reply(.failure(Self.error(refusal, docking: token)))
            }
            guard let docked = place.window.pane(token: token), let tab = place.window.controller(docked.tab) else {
                return reply(.failure(ControlError(.notFound, "Pane \(token) closed as it docked.")))
            }
            if request.args.focus == true {
                docked.pane.surfaceID.map { place.window.focus($0, in: docked.tab) }
                raise(place.window)
            }
            place.window.layOutUnmounted(tab)
            let listed = tab.geometry().placing(place.window.listing(of: docked.pane, in: docked.tab))
            guard let bounds = listed.bounds else {
                return reply(.failure(ControlError(.failed, "Pane \(token) docked, and its tab has not drawn it.")))
            }
            reply(.success(PaneBoundsResult(pane: token, address: address, bounds: bounds)))
        }
    }

    static func error(_ refusal: FloatDock.Refusal, docking token: Int) -> ControlError {
        switch refusal {
        case .outlivesParentNow(let late): ControlError(error(late, docking: token).code, refusal.message)
        case .notAgentFloat:
            ControlError(.badRequest, "Pane \(token) is not an agent float, and pane.dock docks only those.")
        case .closed: ControlError(.notFound, "Pane \(token) closed before it docked.")
        case .otherMachine, .noRoom, .focusMode, .serverNeedsUpdate: ControlError(.refused, refusal.message)
        case .notStarted, .serverFailed, .serverUnconfirmed: ControlError(.failed, refusal.message)
        }
    }
}
