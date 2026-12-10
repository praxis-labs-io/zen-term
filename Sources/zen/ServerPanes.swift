import ControlProtocol
import Foundation
import ServerKit

// The terminals this machine's server holds, live and ended, as zen's pane verbs address and list them, with what
// the app shows of each when it answers.
struct ServerPanes {
    let terminals: [ServerTerminal]
    let live: ServerLayout
    var shown: ViewResult?

    static func read(_ connection: ServerConnection, caller: String?, shown: ViewResult? = nil) async throws
        -> ServerPanes
    {
        let terminals = try await connection.terminals(includingFinished: true)
        let machines = try await connection.machines()
        return ServerPanes(
            terminals: terminals,
            live: ServerLayout(
                terminals: terminals.filter(\.isLive), machines: machines, documents: [], caller: caller,
                core: connection.coreID),
            shown: shown)
    }

    // A pane that ended answers to its token or name until a live one takes it, the newest when several did.
    func pane(_ address: ControlAddress.Pane?) throws(ZenFailure) -> ServerTerminal {
        do {
            return try live.pane(address)
        } catch {
            guard let address, let ended = newestEnded(address) else { throw error }
            return ended
        }
    }

    func listing(_ terminal: ServerTerminal) -> ListResult.Pane {
        let served = PaneListing.pane(
            of: terminal, parent: terminal.parent.flatMap { parent in terminals.first { $0.address == parent } })
        guard let app = shown?.pane(address: terminal.address) else { return served }
        return ServerListing.pane(app, serving: served)
    }

    func terminal(at address: String) -> ServerTerminal? { terminals.first { $0.address == address } }

    private func newestEnded(_ address: ControlAddress.Pane) -> ServerTerminal? {
        let ended = terminals.filter { !$0.isLive }
        let matching: [ServerTerminal]
        switch address {
        case .token(let token):
            matching = ended.filter {
                TerminalAddress.machine(of: $0.address) == nil && PaneListing.token(of: $0) == token
            }
        case .name(let name):
            let named = ended.filter { $0.labels[ServerLabel.name] == name || $0.address == name }
            let own = live.callerTerminal.map { caller in named.filter { live.isChild($0, of: caller) } } ?? []
            matching = own.isEmpty ? named : own
        }
        return matching.max { (PaneListing.token(of: $0) ?? -1) < (PaneListing.token(of: $1) ?? -1) }
    }
}
