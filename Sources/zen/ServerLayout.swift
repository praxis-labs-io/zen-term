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

    static func read(_ connection: ServerConnection, caller: String?) async throws -> ServerLayout {
        let terminals = try await connection.terminals()
        let machines = try await connection.machines()
        var documents: [Held] = []
        let connected: [String?] = machines.filter { $0.state == "connected" }.map(\.name)
        for machine in [nil] + connected {
            guard let json = try? await connection.document(named: LayoutDocument.name, on: machine).json,
                let document = try? LayoutDocument.decode(json)
            else { continue }
            documents.append(Held(machine: machine, document: machine.map { document.qualified(by: $0) } ?? document))
        }
        return ServerLayout(terminals: terminals, machines: machines, documents: documents, caller: caller)
    }

    // The window the app would show holds every workspace these documents hold.
    var holdsOneWorkspace: Bool { documents.map(\.document.workspaces.count).reduce(0, +) == 1 }

    var callerTerminal: ServerTerminal? { caller.flatMap { address in terminals.first { $0.address == address } } }

    func pane(_ address: ControlAddress.Pane?) throws(ZenFailure) -> ServerTerminal {
        switch address {
        case .token(let token):
            let found = terminals.first { Self.machine(of: $0.address) == nil && PaneListing.token(of: $0) == token }
            guard let found else {
                throw Self.failure(.notFound, "There is no pane \(token).")
            }
            return found
        case .name(let name):
            if let machine = offlineMachine(holding: name) { throw .app(OfflineRefusal.message(machine.name)) }
            let named = terminals.filter { $0.labels[ServerLabel.name] == name }
            if let callerTerminal, let own = named.first(where: { Self.isChild($0, of: callerTerminal) }) {
                return own
            }
            guard named.count < 2 else { throw Self.failure(.ambiguous, "\(named.count) panes are named \(name).") }
            guard let only = named.first ?? terminals.first(where: { $0.address == name }) else {
                throw Self.failure(.notFound, "There is no pane named \(name).")
            }
            return only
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
        let matches = documents.flatMap { held in
            held.document.workspaces.filter { Self.names($0, address) }.compactMap { workspace in
                workspace.tabs.first.map { Place(machine: held.machine, workspace: workspace, tab: $0) }
            }
        }
        switch matches.count {
        case 0:
            try refuseUnread()
            throw Self.failure(.notFound, "No workspace is open at \(address).")
        case 1: return matches[0]
        default: throw Self.failure(.ambiguous, "\(address) names \(matches.count) open workspaces.")
        }
    }

    static func title(of workspace: LayoutDocument.Workspace) -> String {
        given(workspace) ?? URL(fileURLWithPath: workspace.folder).lastPathComponent
    }

    // The app titles an unnamed workspace by its active tab's folder, which only the app knows.
    private static func given(_ workspace: LayoutDocument.Workspace) -> String? {
        workspace.pinnedName ?? workspace.name
    }

    static func machine(of address: String) -> String? {
        address.firstIndex(of: "/").map { String(address[..<$0]) }
    }

    // A token is its own Mac's, so a parent's token names it only on the child's machine.
    static func isChild(_ terminal: ServerTerminal, of parent: ServerTerminal) -> Bool {
        machine(of: terminal.address) == machine(of: parent.address)
            && PaneListing.token(of: parent).map { terminal.labels[ServerLabel.parent] == String($0) } == true
    }

    private static func names(_ workspace: LayoutDocument.Workspace, _ address: String) -> Bool {
        switch ControlAddress.Workspace(address) {
        case .folder(let path):
            return URL(fileURLWithPath: workspace.folder).standardizedFileURL.path
                == URL(fileURLWithPath: path).standardizedFileURL.path
        case .title(let title): return title == given(workspace)
        }
    }

    func offlineMachine(holding address: String) -> ServerMachine? {
        let name = Self.machine(of: address)
        return machines.first { $0.name == name && ServerMachine.offlineStates.contains($0.state) }
    }

    // An address no readable document holds may be an offline machine's, whose document can't be read until it connects.
    private func refuseUnread() throws(ZenFailure) {
        let held = Set(documents.compactMap(\.machine))
        let unread = machines.filter { ServerMachine.offlineStates.contains($0.state) && !held.contains($0.name) }
        guard !unread.isEmpty else { return }
        throw .app(OfflineRefusal.message(unread.map(\.name)))
    }

    static func failure(_ code: ControlErrorCode, _ message: String) -> ZenFailure {
        failure(ControlError(code, message))
    }

    static func failure(_ error: ControlError) -> ZenFailure { .app(ControlClient.describe(error)) }
}
