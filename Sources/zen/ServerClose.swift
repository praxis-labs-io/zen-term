import ControlProtocol
import Foundation
import LayoutKit
import ServerKit

// What closing a pane, tab or workspace ends while no app answers: its terminals and the helpers that close with them,
// refused in the app's words when that would stop work or empty the window.
struct ServerClose {
    // A closed tab or workspace leaves its document by its key, even when a pane of it has no live terminal.
    enum Keyed: Equatable {
        case tab(UUID)
        case workspace(UUID)
    }

    let name: String
    let ending: [ServerTerminal]
    var spared: String?
    var keyed: (machine: String?, key: Keyed)?
    var closesWindow = false

    static func pane(_ pane: ServerTerminal, in layout: ServerLayout) throws(ZenFailure) -> ServerClose {
        let argument = PaneListing.pane(of: pane).argument
        if let drawers = layout.place(of: pane.address)?.tab.drawers,
            [drawers.bottom, drawers.right].contains(where: { $0?.terminal == pane.address })
        {
            throw ServerLayout.failure(.badRequest, "Pane \(argument) is a drawer, which pane.close leaves open.")
        }
        let byParent = layout.callerTerminal.map { layout.isChild(pane, of: $0) } == true
        let spared = byParent ? pane.address : nil
        if let place = layout.place(of: pane.address), place.tab.panes.terminals.map(\.terminal) == [pane.address] {
            let tab = tab(place, in: layout)
            return ServerClose(
                name: "pane \(argument)", ending: tab.ending, spared: spared, keyed: tab.keyed,
                closesWindow: tab.closesWindow)
        }
        return ServerClose(name: "pane \(argument)", ending: helpers(of: [pane], in: layout) + [pane], spared: spared)
    }

    static func tab(_ place: ServerLayout.Place, in layout: ServerLayout) -> ServerClose {
        let members = members(of: [place.tab], workspace: nil, in: layout)
        return ServerClose(
            name: "tab \(place.tab.key.uuidString)", ending: helpers(of: members, in: layout) + members,
            keyed: (place.machine, .tab(place.tab.key)),
            closesWindow: place.workspace.tabs.count == 1 && layout.holdsOneWorkspace)
    }

    static func workspace(_ place: ServerLayout.Place, in layout: ServerLayout) -> ServerClose {
        let members = members(of: place.workspace.tabs, workspace: place.workspace.key, in: layout)
        return ServerClose(
            name: "workspace \(ServerLayout.title(of: place.workspace))",
            ending: helpers(of: members, in: layout) + members,
            keyed: (place.machine, .workspace(place.workspace.key)), closesWindow: layout.holdsOneWorkspace)
    }

    var refusal: ControlError? {
        let busy = ending.filter { $0.isBusy && $0.address != spared }
        guard !busy.isEmpty || closesWindow else { return nil }
        let floats = busy.filter { $0.labels[ServerLabel.tool] != nil }
        return CloseRefusal.error(
            closing: name, closesWindow: closesWindow, isRunning: !busy.isEmpty,
            panes: busy.filter { $0.labels[ServerLabel.tool] == nil }.map { PaneListing.pane(of: $0) },
            floats: floats.map { terminal in
                [terminal.title, terminal.labels[ServerLabel.tool]].compactMap { $0 }.first { !$0.isEmpty }
                    ?? terminal.address
            })
    }

    func check(in layout: ServerLayout, force: Bool) throws(ZenFailure) {
        if let machine = ending.lazy.compactMap({ layout.offlineMachine(holding: $0.address) }).first {
            throw .app(OfflineRefusal.message(machine.name))
        }
        if let unread = ending.lazy.map({ TerminalAddress.machine(of: $0.address) }).first(where: {
            layout.unreadable.contains($0)
        }) {
            throw ServerLayout.failure(
                .refused,
                "\(unread.map { "\($0)'s" } ?? "This Mac's") layout can't be read, so zen can't close its panes.")
        }
        if !force, let refusal { throw ServerLayout.failure(refusal) }
    }

    func run(on connection: ServerConnection, in layout: ServerLayout, force: Bool) async throws {
        try await run(
            in: layout, force: force, store: { LayoutStore.on($0, connection) },
            kill: { _ = try await connection.kill($0) })
    }

    // The document changes before any kill, and the caller's own terminal ends last: ending it hangs up this zen.
    func run(
        in layout: ServerLayout, force: Bool, store: (String?) -> LayoutStore,
        kill: (String) async throws -> Void
    ) async throws {
        try check(in: layout, force: force)
        let closed = closedAddresses(in: layout)
        if let keyed {
            let planned = Self.recorded(keyed.key, in: layout.documents.first { $0.machine == keyed.machine }?.document)
                .map { address in keyed.machine.flatMap { LayoutDocument.bare(address, on: $0) } ?? address }
            try await store(keyed.machine).change(gone: "") { document in
                guard Self.recorded(keyed.key, in: document) == Set(planned) else {
                    throw ServerLayout.failure(
                        .refused, "The layout changed while zen was closing \(name), so nothing closed. Run it again.")
                }
                let removed = document.removingTerminals(closed[keyed.machine] ?? [])
                switch keyed.key {
                case .tab(let key): return removed.removingTab(key)
                case .workspace(let key): return removed.removingWorkspace(key)
                }
            }
        }
        for (machine, addresses) in closed where keyed == nil || machine != keyed?.machine {
            try await store(machine).change(gone: "") { $0.removingTerminals(addresses) }
        }
        let addresses = ending.map(\.address)
        for address in addresses.filter({ $0 != layout.caller }) + addresses.filter({ $0 == layout.caller }) {
            do {
                try await kill(address)
            } catch ServerError.refused(kind: "not_found", _, _) {
                continue
            }
        }
    }

    // The terminals a tab or workspace records, as its document names them.
    private static func recorded(_ key: Keyed, in document: LayoutDocument?) -> Set<String> {
        let tabs = document?.workspaces.flatMap { workspace in
            switch key {
            case .tab(let key): workspace.tabs.filter { $0.key == key }
            case .workspace(let key): workspace.key == key ? workspace.tabs : []
            }
        }
        return Set((tabs ?? []).flatMap(\.terminals).compactMap(\.terminal))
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
                    && parents.contains { layout.isChild(terminal, of: $0) }
            }
            ending.formUnion(children.map(\.address))
            found = children + found
            parents = children
        }
        return found
    }
}
