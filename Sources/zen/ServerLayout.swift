import ControlProtocol
import Foundation
import LayoutKit
import ServerKit

// The layout this machine's server holds while no app answers: its live terminals and machines, and each reachable
// machine's layout document with its addresses as this server names them. Resolves zen's addresses the way the app does.
struct ServerLayout {
    struct Held {
        let machine: String?
        let document: LayoutDocument
    }

    struct Place {
        let machine: String?
        let workspace: LayoutDocument.Workspace
        let tab: LayoutDocument.Tab
    }

    let terminals: [ServerTerminal]
    let machines: [ServerMachine]
    let documents: [Held]
    let caller: String?
    var core: String?
    // Why each machine's document can't be read here, by machine, nil for this server's own.
    var unreadable: [String?: ZenFailure] = [:]
    // A close counts the helpers on a machine that is not connected, which `terminals` leaves out.
    var offline: [ServerTerminal] = []

    // Without `documents`, only the terminals and machines, for a caller that has the app's view.
    static func read(
        _ connection: ServerConnection, caller: String?, documents reads: Bool = true,
        offline readsOffline: Bool = false
    ) async throws -> ServerLayout {
        let terminals = try await connection.terminals()
        let machines = try await connection.machines()
        var documents: [Held] = []
        var unreadable: [String?: ZenFailure] = [:]
        let connected = machines.filter { $0.state == "connected" }
        let ids = ids(core: connection.coreID, machines: machines)
        for machine in reads ? [nil] + connected.map(\.name) : [] {
            do {
                guard let document = try await document(on: machine, from: connection) else { continue }
                documents.append(held(document, on: machine, ids: ids))
            } catch {
                unreadable[machine] = error
            }
        }
        let away = readsOffline ? machines.filter { $0.state != "connected" }.map(\.name) : []
        let offline =
            away.isEmpty ? [] : offline(in: try await connection.watchedTerminals(), on: away, besides: terminals)
        return ServerLayout(
            terminals: terminals, machines: machines, documents: documents, caller: caller, core: connection.coreID,
            unreadable: unreadable, offline: offline)
    }

    static func offline(in snapshot: [ServerTerminal], on machines: [String], besides listed: [ServerTerminal])
        -> [ServerTerminal]
    {
        let held = Set(listed.map(\.address))
        return snapshot.filter { terminal in
            terminal.isLive && !held.contains(terminal.address)
                && TerminalAddress.machine(of: terminal.address).map(machines.contains) == true
        }
    }

    // `machine`'s layout document, nil for this server's own machine, or nil when none is written yet.
    static func document(on machine: String?, from connection: ServerConnection) async throws(ZenFailure)
        -> LayoutDocument?
    {
        do {
            return try await connection.document(named: LayoutDocument.name, on: machine).json.map(
                LayoutDocument.decode)
        } catch LayoutDocument.Unreadable.newer(let schema) {
            throw LayoutStore.newer(schema)
        } catch {
            throw failure(
                .refused, "\(machine.map { "\($0)'s" } ?? "This Mac's") layout can't be read, so zen can't change it.")
        }
    }

    // A document another server store wrote names that store's terminals, which this one may number for others.
    static func held(_ document: LayoutDocument, on machine: String?, ids: LayoutDocument.ServerIDs) -> Held {
        let bound = document.forgettingTerminals(unlessWrittenBy: ids.id(of: machine))
        return Held(machine: machine, document: bound.seen(from: machine, ids: ids))
    }

    static func ids(core: String?, machines: [ServerMachine]) -> LayoutDocument.ServerIDs {
        LayoutDocument.ServerIDs(
            core: core, byName: Dictionary(machines.map { ($0.name, $0.id) }) { first, _ in first })
    }

    var ids: LayoutDocument.ServerIDs { Self.ids(core: core, machines: machines) }

    var callerTerminal: ServerTerminal? { caller.flatMap { address in terminals.first { $0.address == address } } }

    func pane(_ address: ControlAddress.Pane?) throws(ZenFailure) -> ServerTerminal {
        switch address {
        case .token(let token):
            let found = terminals.filter { PaneListing.token(of: $0, startedOn: core) == token }
            guard found.count < 2 else {
                let addresses = found.map(\.address).joined(separator: ", ")
                throw Self.failure(
                    .ambiguous, "\(found.count) panes are pane \(token): \(addresses). Name one by its address.")
            }
            guard let only = found.first else { throw Self.failure(.notFound, "There is no pane \(token).") }
            return only
        case .name(let name):
            if let machine = offlineMachine(holding: name) { throw .app(OfflineRefusal.message(machine.name)) }
            let named = terminals.filter { $0.labels[ServerLabel.name] == name }
            let own = callerTerminal.flatMap { caller in named.first { isChild($0, of: caller) } }
            guard own != nil || named.count < 2 else {
                throw Self.failure(.ambiguous, "\(named.count) panes are named \(name).")
            }
            let addressed = terminals.first { $0.address == name }
            guard let found = own ?? named.first ?? addressed else {
                throw Self.failure(.notFound, "There is no pane named \(name).")
            }
            if let addressed, addressed.address != found.address {
                throw Self.failure(
                    .ambiguous,
                    PaneAmbiguity.message(
                        name, named: PaneListing.token(of: found, startedOn: core).map(String.init) ?? found.address,
                        addressed: PaneListing.token(of: addressed, startedOn: core).map(String.init)
                            ?? addressed.address))
            }
            return found
        case nil:
            guard let callerTerminal else { throw Self.failure(.notFound, "No pane is open.") }
            return callerTerminal
        }
    }

    func place(of address: String) -> Place? {
        for held in documents {
            for workspace in held.document.workspaces {
                if let tab = workspace.tabs.first(where: { $0.terminals.contains { $0.terminal == address } }) {
                    return Place(machine: held.machine, workspace: workspace, tab: tab)
                }
            }
        }
        return nil
    }

    func place(ofTab key: UUID) -> Place? {
        for held in documents {
            for workspace in held.document.workspaces {
                if let tab = workspace.tabs.first(where: { $0.key == key }) {
                    return Place(machine: held.machine, workspace: workspace, tab: tab)
                }
            }
        }
        return nil
    }

    func tab(_ address: String?) throws(ZenFailure) -> Place {
        guard let address else {
            guard let callerTerminal else { throw Self.failure(.notFound, "No tab is open.") }
            let labeled = callerTerminal.labels[ServerLabel.tab].flatMap(UUID.init(uuidString:))
            guard let place = place(of: callerTerminal.address) ?? labeled.flatMap(place(ofTab:)) else {
                throw Self.failure(.notFound, "No tab is open.")
            }
            return place
        }
        if ControlAddress.tab(address) != nil {
            throw .noInstance(
                "\(address) names a tab in ZenTerm's window, and ZenTerm isn't running. Start it, or run zen in a pane of that tab."
            )
        }
        guard let key = UUID(uuidString: address) else {
            throw Self.failure(.badRequest, "\(address) is not a tab address like w1.t3, or a tab key.")
        }
        guard let place = place(ofTab: key) else {
            try refuseUnread()
            throw Self.failure(.notFound, "There is no tab \(address).")
        }
        return place
    }

    func workspace(_ address: String?) throws(ZenFailure) -> Place {
        guard let address else {
            do {
                return try tab(nil)
            } catch {
                throw Self.failure(.notFound, "No workspace is open.")
            }
        }
        let matches = workspaces(named: address)
        switch matches.count {
        case 0:
            try refuseUnread()
            throw Self.failure(.notFound, "No workspace is open at \(address).")
        case 1: return matches[0]
        default: throw Self.failure(.ambiguous, "\(address) names \(matches.count) open workspaces.")
        }
    }

    func workspaces(named address: String) -> [Place] {
        documents.flatMap { held in
            held.document.workspaces.filter { Self.names($0, address) }.compactMap { workspace in
                workspace.tabs.first.map { Place(machine: held.machine, workspace: workspace, tab: $0) }
            }
        }
    }

    // The key of a workspace a `workspace` placement asks for, which no document holds until an app attaches.
    func madeWorkspace(_ address: String) throws(ZenFailure) -> String? {
        let held = Set(documents.flatMap { $0.document.workspaces.map(\.key.uuidString) })
        let made = terminals.filter { terminal in
            guard terminal.isLive, terminal.labels[ServerLabel.place] == "workspace",
                !held.contains(terminal.labels[ServerLabel.workspace] ?? "")
            else { return false }
            switch ControlAddress.Workspace(address) {
            case .folder(let path):
                return URL(fileURLWithPath: terminal.cwd).standardizedFileURL.path
                    == URL(fileURLWithPath: path).standardizedFileURL.path
            case .title(let title):
                let given = terminal.labels[ServerLabel.title]
                return title == DisplayName.singleLine(given ?? URL(fileURLWithPath: terminal.cwd).lastPathComponent)
            }
        }
        let keys = Set(made.compactMap { $0.labels[ServerLabel.workspace] })
        guard keys.count < 2 else { throw Self.failure(.ambiguous, "\(address) names \(keys.count) new workspaces.") }
        return keys.first
    }

    static func title(of workspace: LayoutDocument.Workspace) -> String {
        given(workspace) ?? URL(fileURLWithPath: workspace.folder).lastPathComponent
    }

    // The app titles an unnamed workspace by its active tab's folder, which only the app knows.
    private static func given(_ workspace: LayoutDocument.Workspace) -> String? {
        workspace.pinnedName ?? workspace.name
    }

    // Only one `view` shows, since the app looks only at the panes it shows, and a token is the app's, on any machine.
    func callersHelper(_ pane: ControlAddress.Pane?, shownIn view: ViewResult?) -> String? {
        let shown: ListResult.Pane? =
            if case .token(let token) = pane { view?.pane(token: token) } else {
                (try? self.pane(pane)).flatMap { view?.pane(address: $0.address) }
            }
        guard let shown, let closing = terminals.first(where: { $0.address == shown.address }), isCallersChild(closing)
        else { return nil }
        return closing.address
    }

    func isCallersChild(_ terminal: ServerTerminal) -> Bool {
        callerTerminal.map { isChild(terminal, of: $0) } == true
    }

    func isChild(_ terminal: ServerTerminal, of parent: ServerTerminal) -> Bool {
        terminal.labels[ServerLabel.parent].flatMap {
            TerminalAddress.labeled($0, besideTerminalAt: terminal.address, name: machineName(ofServer:))
        } == parent.address
    }

    // A parent on a Mac that added this machine runs on a server this one never added, which lists none of its
    // terminals. This server's own record names it by the address that reaches it.
    func awayParent(of terminal: ServerTerminal) -> String? {
        guard let label = terminal.labels[ServerLabel.parent], label.contains("/"),
            TerminalAddress.labeled(label, besideTerminalAt: terminal.address, name: machineName(ofServer:)) == nil
        else { return nil }
        return terminal.parent
    }

    private func machineName(ofServer id: String) -> String?? {
        if id == core { return .some(nil) }
        return machines.first { $0.id == id }.map { .some($0.name) } ?? nil
    }

    // `here` names this server's own machine. Nil for a server id no machine has here.
    func machineName(ofServer id: String, here: String?) -> String? {
        switch machineName(ofServer: id) {
        case .some(nil): here
        case .some(let name): name
        case nil: nil
        }
    }

    private static func names(_ workspace: LayoutDocument.Workspace, _ address: String) -> Bool {
        ControlAddress.Workspace(address).names(title: given(workspace), folder: workspace.folder)
    }

    func offlineMachine(holding address: String) -> ServerMachine? {
        let name = TerminalAddress.machine(of: address)
        return machines.first { $0.name == name && ServerMachine.offlineStates.contains($0.state) }
    }

    // An address no readable document holds may be in a document zen couldn't read: an offline machine's, or one it
    // can't decode.
    private func refuseUnread() throws(ZenFailure) {
        let held = Set(documents.compactMap(\.machine))
        let unread = machines.filter { ServerMachine.offlineStates.contains($0.state) && !held.contains($0.name) }
        if !unread.isEmpty { throw .app(OfflineRefusal.message(unread.map(\.name))) }
        if let failure = unreadable.values.first { throw failure }
    }

    static func failure(_ code: ControlErrorCode, _ message: String) -> ZenFailure {
        failure(ControlError(code, message))
    }

    static func failure(_ error: ControlError) -> ZenFailure { .app(ControlClient.describe(error)) }
}
