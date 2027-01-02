import ControlProtocol
import Foundation
import ServerKit
import ZenTermCore

// The terminals this machine's server holds, live and ended, as zen's pane verbs address and list them, with what
// the app shows of each when it answers.
struct ServerPanes {
    let terminals: [ServerTerminal]
    let live: ServerLayout
    var shown: ViewResult?
    // The caller's parent on a Mac that added this machine, answering only to its exact address.
    var awayParent: ServerTerminal?
    // The name this machine's server calls itself.
    var here: String?

    // Fetches the caller's parent on a Mac that added this machine only when `address` names it, so verbs on this
    // machine's panes never wait on that Mac.
    static func read(
        _ connection: ServerConnection, caller: String?, shown: ViewResult? = nil,
        reaching address: ControlAddress.Pane? = nil
    ) async throws -> ServerPanes {
        let terminals = try await connection.terminals(includingFinished: true)
        let live = ServerLayout(
            terminals: terminals.filter(\.isLive), machines: try await connection.machines(), documents: [],
            caller: caller, core: connection.coreID)
        var away: ServerTerminal?
        if case .name(let name) = address, let parent = live.callerTerminal.flatMap(live.awayParent(of:)),
            parent == name
        {
            away = try? await connection.terminal(parent)
        }
        return ServerPanes(
            terminals: terminals, live: live, shown: shown, awayParent: away, here: connection.machineName)
    }

    // A pane that ended answers to its token or name while no live one has it, the newest when several did. With
    // `onlyCallers`, a name finds only a pane the caller started.
    func pane(_ address: ControlAddress.Pane?, onlyCallers: Bool = false) throws(ZenFailure) -> ServerTerminal {
        guard address != nil || live.caller != nil else {
            throw ServerLayout.failure(.badRequest, "Name a pane: outside a pane, zen has no pane of its own.")
        }
        if case .token(let token) = address, let pane = shown?.pane(token: token),
            let terminal = pane.address.flatMap(terminal(at:)),
            PaneListing.auxiliaryToken(of: pane, serving: terminal, core: live.core) == token
        {
            return terminal
        }
        if case .name(let name) = address, let awayParent, awayParent.address == name { return awayParent }
        do {
            return try live.pane(address, onlyCallers: onlyCallers, beside: shownPages)
        } catch {
            guard let address, !isLive(address), let ended = newestEnded(address, onlyCallers: onlyCallers)
            else { throw error }
            return ended
        }
    }

    private var shownPages: [TargetPane] {
        guard let shown else { return [] }
        let caller = live.caller.flatMap { shown.pane(address: $0)?.token }
        return Page.targets(Page.panes(in: shown), caller: caller).filter { $0.page != nil }
    }

    private func isLive(_ address: ControlAddress.Pane) -> Bool {
        switch address {
        case .token(let token): live.terminals.contains { PaneListing.token(of: $0, startedOn: live.core) == token }
        case .name(let name): live.terminals.contains { $0.labels[ServerLabel.name] == name || $0.address == name }
        }
    }

    func listing(_ terminal: ServerTerminal) -> ListResult.Pane {
        let pane =
            shown?.pane(address: terminal.address).map { ServerListing.pane($0, serving: terminal, in: live) }
            ?? ServerListing.served(terminal, in: live)
        return terminal.firstTask.map { pane.carrying(firstTask: FirstTask($0)) } ?? pane
    }

    // Nil when nobody has typed into it, or from a machine this server has not added.
    func lastTyped(_ terminal: ServerTerminal, now: Date) -> LastTyped? {
        guard let typed = terminal.lastTyped, let id = typed.machine else { return nil }
        let elapsed = max(0, Int64(now.timeIntervalSince1970 * 1000) - typed.ms)
        return LastTyped(machine: live.machineName(ofServer: id, here: here), secondsAgo: Int(elapsed / 1000))
    }

    // A pane the app reopened elsewhere keeps the label of a workspace that is gone, so the app's view goes first.
    func workspace(of terminal: ServerTerminal) -> String? {
        let open = shown?.windows.flatMap(\.workspaces) ?? []
        let holding = open.first { $0.tabs.contains { $0.panes.contains { $0.address == terminal.address } } }
        return holding?.key.uuidString ?? terminal.labels[ServerLabel.workspace]
    }

    func terminal(at address: String) -> ServerTerminal? {
        terminals.first { $0.address == address } ?? awayParent.flatMap { $0.address == address ? $0 : nil }
    }

    private func newestEnded(_ address: ControlAddress.Pane, onlyCallers: Bool) -> ServerTerminal? {
        let ended = terminals.filter { !$0.isLive }
        let matching: [ServerTerminal]
        switch address {
        case .token(let token):
            matching = ended.filter { PaneListing.token(of: $0, startedOn: live.core) == token }
        case .name(let name):
            let named = ended.filter { $0.labels[ServerLabel.name] == name || $0.address == name }
            let own = live.callerTerminal.map { caller in named.filter { live.isChild($0, of: caller) } } ?? []
            matching = own.isEmpty ? named.filter { !onlyCallers || $0.address == name } : own
        }
        return matching.max { serial($0) < serial($1) }
    }

    // A server numbers its terminals in the order they start, `t7` after `t6`, on this machine or another.
    private func serial(_ terminal: ServerTerminal) -> Int {
        terminal.address.split(separator: "/").last.flatMap { Int($0.dropFirst()) } ?? -1
    }
}
