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
        var terminals = try await connection.terminals(includingFinished: true)
        let machines = try await connection.machines()
        if let away = awayParent(of: caller, in: terminals), let parent = try? await connection.terminal(away) {
            terminals.append(parent)
        }
        return ServerPanes(
            terminals: terminals,
            live: ServerLayout(
                terminals: terminals.filter(\.isLive), machines: machines, documents: [], caller: caller,
                core: connection.coreID),
            shown: shown)
    }

    // The caller's parent on a Mac that added this machine, which lists only its own terminals and its machines'.
    static func awayParent(of caller: String?, in terminals: [ServerTerminal]) -> String? {
        guard let parent = caller.flatMap({ caller in terminals.first { $0.address == caller } })?.parent,
            !terminals.contains(where: { $0.address == parent })
        else { return nil }
        return parent
    }

    // A pane that ended answers to its token or name while no live one has it, the newest when several did.
    func pane(_ address: ControlAddress.Pane?) throws(ZenFailure) -> ServerTerminal {
        guard address != nil || live.caller != nil else {
            throw ServerLayout.failure(.badRequest, "Name a pane: outside a pane, zen has no pane of its own.")
        }
        do {
            return try live.pane(address)
        } catch {
            guard let address, !isLive(address), let ended = newestEnded(address) else { throw error }
            return ended
        }
    }

    private func isLive(_ address: ControlAddress.Pane) -> Bool {
        switch address {
        case .token(let token): live.terminals.contains { PaneListing.token(of: $0, startedOn: live.core) == token }
        case .name(let name): live.terminals.contains { $0.labels[ServerLabel.name] == name || $0.address == name }
        }
    }

    func listing(_ terminal: ServerTerminal) -> ListResult.Pane {
        let served = PaneListing.pane(
            of: terminal, startedOn: live.core, parent: ServerListing.parent(of: terminal, in: live))
        guard let app = shown?.pane(address: terminal.address) else { return served }
        return ServerListing.pane(app, serving: served)
    }

    func terminal(at address: String) -> ServerTerminal? { terminals.first { $0.address == address } }

    private func newestEnded(_ address: ControlAddress.Pane) -> ServerTerminal? {
        let ended = terminals.filter { !$0.isLive }
        let matching: [ServerTerminal]
        switch address {
        case .token(let token):
            matching = ended.filter { PaneListing.token(of: $0, startedOn: live.core) == token }
        case .name(let name):
            let named = ended.filter { $0.labels[ServerLabel.name] == name || $0.address == name }
            let own = live.callerTerminal.map { caller in named.filter { live.isChild($0, of: caller) } } ?? []
            matching = own.isEmpty ? named : own
        }
        return matching.max { serial($0) < serial($1) }
    }

    // A server numbers its terminals in the order they start, `t7` after `t6`, on this machine or another.
    private func serial(_ terminal: ServerTerminal) -> Int {
        terminal.address.split(separator: "/").last.flatMap { Int($0.dropFirst()) } ?? -1
    }
}
