import ControlProtocol
import ServerKit
import ZenTermCore

extension ControlResponder {
    // ZenTerm Server relays a terminal on another machine as the pane showing it, within the core's `relayed_refusal`.
    func admitted(_ request: ControlRequest) -> Result<ControlRequest, ControlError> {
        guard let terminal = request.caller?.terminal else { return .success(request) }
        guard let machine = TerminalAddress.machine(of: terminal), let shown = openPane(at: terminal) else {
            return .failure(
                ControlError(
                    .notShown, "The ZenTerm app that started this pane no longer shows it, so it can't open its pages.")
            )
        }
        if request.cmd == .pageOpen,
            shown.window.controller(shown.tab)?.machine().name.map(MachineNames.name) != machine
        {
            return .failure(ControlError(.refused, "Open the page from a tab on this terminal's machine."))
        }
        let caller = ControlCaller(pane: shown.pane.token, cwd: nil, terminal: terminal)
        let relayed = ControlRequest(id: request.id, cmd: request.cmd, args: request.args, caller: caller, v: request.v)
        let target = request.args.pane.flatMap { _ in pages.page(request.args.pane, for: relayed) }
        let isOwn =
            target.map { place in
                place.page.tunnel.map { MachineNames.name($0.machine) } == machine
                    && place.pane.record.parent == shown.pane.token
            } ?? false
        if let refusal = controlRelayedRefusal(
            command: request.cmd.rawValue, pane: request.args.pane?.target, openedByCaller: isOwn)
        {
            return .failure(ControlError(refusal))
        }
        if let error = pageRefusal(relayed) { return .failure(error) }
        var args = request.args
        args.workspace = nil
        args.pane = target.map { .token($0.pane.token) }
        return .success(ControlRequest(id: request.id, cmd: request.cmd, args: args, caller: caller, v: request.v))
    }
}
