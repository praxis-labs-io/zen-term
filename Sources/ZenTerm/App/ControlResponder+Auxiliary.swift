import ControlProtocol
import TerminalKit

extension ControlResponder {
    func openAuxiliary(_ request: ControlRequest, reply: @escaping (ControlReply) -> Void) {
        let edge: DrawerEdge?
        switch (request.cmd, request.args.edge) {
        case (.paneDrawer, .bottom?): edge = .bottom
        case (.paneDrawer, .right?): edge = .right
        case (.paneScratch, _): edge = nil
        default: return reply(.failure(ControlError(.badRequest, "pane.drawer needs a bottom or right edge.")))
        }
        if let command = request.args.command, command.isEmpty || command.utf8.contains(0) {
            return reply(.failure(ControlError(.badRequest, "Pass a nonempty command.")))
        }
        switch auxiliaryTab(request).flatMap({ place in
            place.openAuxiliary(request.args, edge: edge).map { (place, $0) }
        }) {
        case .failure(let error): reply(.failure(error))
        case .success(let (place, pane)):
            guard let surface = pane.surface else {
                return reply(.failure(ControlError(.refused, "The pane could not start.")))
            }
            if request.args.focus == true, let id = pane.surfaceID {
                place.focus(id)
                raise(place.window)
            }
            Task {
                let address =
                    if let existing = terminalAddress(surface) { existing } else {
                        await place.window.terminalServer?.launchedAddress(of: surface)
                    }
                guard let address
                else { return reply(.failure(ControlError(.refused, "The pane has no server terminal."))) }
                reply(.success(PaneRunResult(pane: pane.token, address: address, firstTask: nil)))
            }
        }
    }

    private func auxiliaryTab(_ request: ControlRequest) -> Result<TabPlace, ControlError> {
        guard let workspace = request.args.workspace else { return tab(request.args.tab, for: request) }
        if request.args.tab != nil { return .failure(ControlError(.badRequest, "Pass a tab or workspace, not both.")) }
        return self.workspace(workspace, for: request).flatMap { place in
            guard let id = place.window.activeTab(of: place.id) else {
                return .failure(ControlError(.notFound, "No tab is open in that workspace."))
            }
            return .success(TabPlace(window: place.window, id: id))
        }
    }
}
