import ControlProtocol
import Foundation
import LayoutKit
import ServerKit

// What closing a pane, tab or workspace ends while no app answers: its terminals and the helpers that close with them,
// refused in the app's words when that would stop work.
struct ServerClose {
    let name: String
    let ending: [ServerTerminal]
    var spared: String?

    static func pane(_ pane: ServerTerminal, in layout: ServerLayout) throws(ZenFailure) -> ServerClose {
        let argument = PaneListing.pane(of: pane).argument
        if let drawers = layout.place(of: pane.address)?.tab.drawers,
            [drawers.bottom, drawers.right].contains(where: { $0?.terminal == pane.address })
        {
            throw ServerLayout.failure(.badRequest, "Pane \(argument) is a drawer, which pane.close leaves open.")
        }
        let byParent = layout.callerTerminal.map { ServerLayout.isChild(pane, of: $0) } == true
        return ServerClose(
            name: "pane \(argument)", ending: helpers(of: [pane], in: layout) + [pane],
            spared: byParent ? pane.address : nil)
    }

    static func tab(_ place: ServerLayout.Place, in layout: ServerLayout) -> ServerClose {
        let members = members(of: [place.tab], workspace: nil, in: layout)
        return ServerClose(name: "tab \(place.tab.key.uuidString)", ending: helpers(of: members, in: layout) + members)
    }

    static func workspace(_ place: ServerLayout.Place, in layout: ServerLayout) -> ServerClose {
        let members = members(of: place.workspace.tabs, workspace: place.workspace.key, in: layout)
        return ServerClose(
            name: "workspace \(ServerLayout.title(of: place.workspace))",
            ending: helpers(of: members, in: layout) + members)
    }

    var refusal: ControlError? {
        let busy = ending.filter { $0.isBusy && $0.address != spared }
        guard !busy.isEmpty else { return nil }
        let floats = busy.filter { $0.labels[ServerLabel.tool] != nil }
        return CloseRefusal.error(
            closing: name, isRunning: true,
            panes: busy.filter { $0.labels[ServerLabel.tool] == nil }.map { PaneListing.pane(of: $0) },
            floats: floats.map { $0.title ?? $0.labels[ServerLabel.tool] ?? $0.address })
    }

    func check(in layout: ServerLayout, force: Bool) throws(ZenFailure) {
        if let machine = ending.lazy.compactMap({ layout.offlineMachine(holding: $0.address) }).first {
            throw .app(OfflineRefusal.message(machine.name))
        }
        if !force, let refusal { throw ServerLayout.failure(refusal) }
    }

    func run(on connection: ServerConnection, in layout: ServerLayout, force: Bool) async throws {
        try check(in: layout, force: force)
        for terminal in ending {
            do {
                _ = try await connection.kill(terminal.address)
            } catch ServerError.refused(kind: "not_found", _, _) {
                continue
            }
        }
        for (machine, addresses) in closedAddresses(in: layout) {
            try await LayoutStore.on(machine, connection).change(gone: "") { $0.removingTerminals(addresses) }
        }
    }

    // A closed pane leaves its machine's document too, or an app that attaches after the server forgets the ended
    // terminal would start it again. Each document holds its own machine's addresses bare.
    func closedAddresses(in layout: ServerLayout) -> [String?: Set<String>] {
        let ended = Set(ending.map(\.address))
        var closed: [String?: Set<String>] = [:]
        for held in layout.documents {
            let recorded = held.document.workspaces.flatMap { $0.tabs.flatMap(\.terminals) }.compactMap(\.terminal)
            let addresses = recorded.filter(ended.contains).map { address in
                held.machine.flatMap { LayoutDocument.bare(address, on: $0) } ?? address
            }
            if !addresses.isEmpty { closed[held.machine] = Set(addresses) }
        }
        return closed
    }

    private static func members(of tabs: [LayoutDocument.Tab], workspace: UUID?, in layout: ServerLayout)
        -> [ServerTerminal]
    {
        let addresses = Set(tabs.flatMap(\.terminals).compactMap(\.terminal))
        let keys = Set(tabs.map(\.key.uuidString))
        return layout.terminals.filter { terminal in
            addresses.contains(terminal.address) || terminal.labels[ServerLabel.tab].map(keys.contains) == true
                || (workspace != nil && terminal.labels[ServerLabel.workspace] == workspace?.uuidString)
        }
    }

    // A helper closes with the pane that ran it, and its own helpers with it, unless it was run to outlive it.
    private static func helpers(of closing: [ServerTerminal], in layout: ServerLayout) -> [ServerTerminal] {
        var ending = Set(closing.map(\.address))
        var found: [ServerTerminal] = []
        var parents = closing
        while !parents.isEmpty {
            let children = layout.terminals.filter { terminal in
                !ending.contains(terminal.address) && terminal.labels[ServerLabel.outlivesParent] != "true"
                    && parents.contains { ServerLayout.isChild(terminal, of: $0) }
            }
            ending.formUnion(children.map(\.address))
            found = children + found
            parents = children
        }
        return found
    }
}
