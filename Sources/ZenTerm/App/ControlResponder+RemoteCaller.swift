import ControlProtocol

extension ControlResponder {
    // ZenTerm Server relays a terminal on another machine as the pane showing it, within `RelayedCallerScope`.
    func admitted(_ request: ControlRequest) -> Result<ControlRequest, ControlError> {
        guard let terminal = request.caller?.terminal else { return .success(request) }
        guard let shown = locate(paneShowing: terminal) else {
            return .failure(
                ControlError(
                    .notShown, "The ZenTerm app that started this pane no longer shows it, so it can't open its pages.")
            )
        }
        let caller = ControlCaller(pane: shown.pane.token, cwd: nil, terminal: terminal)
        let relayed = ControlRequest(id: request.id, cmd: request.cmd, args: request.args, caller: caller, v: request.v)
        let target = request.args.pane.flatMap { _ in pages.page(request.args.pane, for: relayed) }
        let refusal = RelayedCallerScope.refusal(
            of: request.cmd, pane: request.args.pane, targetParent: target?.page.record.parent,
            caller: shown.pane.token)
        return refusal.map { .failure($0) } ?? .success(relayed)
    }
}
