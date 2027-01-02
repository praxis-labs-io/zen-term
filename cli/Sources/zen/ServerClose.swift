import ControlProtocol
import Foundation
import LayoutKit
import ServerKit
import ZenTermCore

// What closing a pane, tab or workspace ends while no app answers: its terminals and the helpers that close with them,
// refused in the app's words when that would stop work or empty the window.
struct ServerClose {
    // A closed tab or workspace leaves its document by its key, even when a pane of it has no live terminal.
    enum Keyed: Equatable {
        case tab(UUID)
        case tabs(Set<UUID>)
        case workspace(UUID)
    }

    let name: String
    let ending: [ServerTerminal]
    var spared: String?
    var keyed: (machine: String?, key: Keyed)?
    var closesWindow = false
    var core: String?

    static func pane(_ pane: ServerTerminal, in layout: ServerLayout) throws(ZenFailure) -> ServerClose {
        if let machine = layout.offlineMachine(holding: pane.address) {
            throw .app(OfflineRefusal.message(machine.name))
        }
        let argument = PaneListing.pane(of: pane, startedOn: layout.core).argument
        if let drawers = layout.place(of: pane.address)?.tab.drawers,
            [drawers.bottom, drawers.right].contains(where: { $0?.terminal == pane.address })
        {
            throw ServerLayout.failure(.badRequest, "Pane \(argument) is a drawer, which pane.close leaves open.")
        }
        let spared = layout.isCallersChild(pane) ? pane.address : nil
        if let place = layout.place(of: pane.address), place.tab.panes.terminals.map(\.terminal) == [pane.address] {
            return plan(
                "pane \(argument)", closing: members(of: [place.tab], in: layout),
                keyed: (place.machine, .tab(place.tab.key)), spared: spared, in: layout)
        }
        return plan("pane \(argument)", closing: [pane], keyed: nil, spared: spared, in: layout)
    }

    static func tab(_ address: String?, in layout: ServerLayout) throws(ZenFailure) -> ServerClose {
        try refuseUnnamed(.tabClose, address, in: layout)
        let place = try layout.tab(address)
        return plan(
            "tab \(place.tab.key.uuidString)", closing: members(of: [place.tab], in: layout),
            keyed: (place.machine, .tab(place.tab.key)), in: layout)
    }

    // Tabs of one machine's document, which leave it with their workspace when they were all it held.
    static func tabs(_ tabs: [LayoutDocument.Tab], on machine: String?, named name: String, in layout: ServerLayout)
        -> ServerClose
    {
        plan(
            name, closing: members(of: tabs, in: layout),
            keyed: tabs.isEmpty ? nil : (machine, .tabs(Set(tabs.map(\.key)))), in: layout)
    }

    static func workspace(_ address: String?, in layout: ServerLayout) throws(ZenFailure) -> ServerClose {
        try refuseUnnamed(.workspaceClose, address, in: layout)
        let place = try layout.workspace(address)
        return plan(
            "workspace \(ServerLayout.title(of: place.workspace))",
            closing: members(of: place.workspace.tabs, in: layout),
            keyed: (place.machine, .workspace(place.workspace.key)), in: layout)
    }

    private static func refuseUnnamed(
        _ cmd: ControlCommand, _ address: String?, in layout: ServerLayout
    ) throws(ZenFailure) {
        guard
            let refusal = controlUnnamedCloseRefusal(
                command: cmd.rawValue, namesTarget: address != nil, hasCaller: layout.callerTerminal != nil)
        else { return }
        throw ServerLayout.failure(ControlError(refusal))
    }

    // A helper that was its tab's only pane empties that tab, which closes with its drawers and floats, as in the app.
    private static func plan(
        _ name: String, closing seed: [ServerTerminal], keyed: (machine: String?, key: Keyed)?, spared: String? = nil,
        in layout: ServerLayout
    ) -> ServerClose {
        var closing = seed
        var emptiedTabs: Set<UUID> = []
        while true {
            let ending = Set((helpers(of: closing, in: layout) + closing).map(\.address))
            let emptied = layout.documents.flatMap { $0.document.workspaces.flatMap(\.tabs) }.filter {
                !emptiedTabs.contains($0.key) && $0.panes.removing(ending) == nil
            }
            guard !emptied.isEmpty else { break }
            emptiedTabs.formUnion(emptied.map(\.key))
            let present = Set(closing.map(\.address))
            closing += members(of: emptied, besides: emptiedTabs, in: layout).filter { !present.contains($0.address) }
        }
        var close = ServerClose(
            name: name, ending: helpers(of: closing, in: layout) + closing, spared: spared, keyed: keyed,
            core: layout.core)
        let before = layout.documents.map(\.document.workspaces.count).reduce(0, +)
        close.closesWindow =
            before > 0 && layout.documents.map { close.applied(to: $0.document).workspaces.count }.reduce(0, +) == 0
        return close
    }

    // `document` once this close has run, in the addresses `ending` holds.
    private func applied(to document: LayoutDocument) -> LayoutDocument {
        let removed = document.removingTerminals(Set(ending.map(\.address)))
        switch keyed?.key {
        case .tab(let key)?: return removed.removingTab(key)
        case .tabs(let keys)?: return keys.reduce(removed) { $0.removingTab($1) }
        case .workspace(let key)?: return removed.removingWorkspace(key)
        case nil: return removed
        }
    }

    // The running panes and tool floats it would stop, named as the app names them.
    var stopping: (panes: [ListResult.Pane], floats: [String]) {
        let busy = ending.filter { $0.isBusy && $0.address != spared }
        return (
            busy.filter { $0.labels[ServerLabel.tool] == nil }.map { PaneListing.pane(of: $0, startedOn: core) },
            busy.filter { $0.labels[ServerLabel.tool] != nil }.map { terminal in
                [terminal.title, terminal.labels[ServerLabel.tool]].compactMap { $0 }.first { !$0.isEmpty }
                    ?? terminal.address
            }
        )
    }

    var refusal: ControlError? {
        let (panes, floats) = stopping
        let isRunning = !panes.isEmpty || !floats.isEmpty
        guard isRunning || closesWindow else { return nil }
        return CloseRefusal.error(
            closing: name, closesWindow: closesWindow, isRunning: isRunning, panes: panes, floats: floats)
    }

    func check(in layout: ServerLayout, force: Bool) throws(ZenFailure) {
        if let unread = ending.lazy.compactMap({ layout.unreadable[TerminalAddress.machine(of: $0.address)] }).first {
            throw unread
        }
        if !force, let refusal { throw ServerLayout.failure(refusal) }
    }

    func run(on connection: ServerConnection, in layout: ServerLayout, force: Bool) async throws {
        try await run(
            in: layout, force: force, store: { LayoutStore.on($0, connection) },
            kill: { _ = try await connection.kill($0, caller: $1, byUser: false) })
    }

    // The document changes before any kill, and the caller's own terminal ends last: ending it hangs up this zen.
    func run(
        in layout: ServerLayout, force: Bool, store: (String?) -> LayoutStore,
        kill: (_ address: String, _ caller: String?) async throws -> Void
    ) async throws {
        try check(in: layout, force: force)
        let closed = closedAddresses(in: layout)
        guard let keyed else {
            for (machine, addresses) in closed {
                try await store(machine).change(gone: "") { $0.removingTerminals(addresses) }
            }
            return try await end(in: layout, kill: kill)
        }
        let planned = Set(
            Self.recorded(keyed.key, in: layout.documents.first { $0.machine == keyed.machine }?.document).compactMap {
                LayoutDocument.stored($0, on: keyed.machine, ids: layout.ids)
            })
        let core = layout.ids.id(of: keyed.machine)
        let unchanged = { (document: LayoutDocument) throws(ZenFailure) in
            guard Self.recorded(keyed.key, in: document.forgettingTerminals(unlessWrittenBy: core)) == planned else {
                throw ServerLayout.failure(
                    .refused, "The layout changed while zen was closing \(name), so nothing closed. Run it again.")
            }
        }
        try unchanged(try LayoutDocument.decode(try await store(keyed.machine).read().json ?? Data()))
        for (machine, addresses) in closed where machine != keyed.machine {
            try await store(machine).change(gone: "") { $0.removingTerminals(addresses) }
        }
        try await store(keyed.machine).change(gone: "") { document in
            try unchanged(document)
            return applied(to: document.removingTerminals(closed[keyed.machine] ?? []))
        }
        try await end(in: layout, kill: kill)
    }

    // A machine that is not connected refuses the kill. Its terminal ends once it connects again, sent the parent's exit.
    private func end(in layout: ServerLayout, kill: (_ address: String, _ caller: String?) async throws -> Void)
        async throws
    {
        let addresses = ending.map(\.address)
        let offline = Set(layout.offline.map(\.address))
        for address in addresses.filter({ $0 != layout.caller }) + addresses.filter({ $0 == layout.caller }) {
            do {
                try await kill(address, layout.caller)
            } catch ServerError.refused(kind: "not_found", _, _) {
                continue
            } catch ServerError.refused where offline.contains(address) {
                continue
            }
        }
    }

    // The terminals a tab or workspace records, as its document names them.
    private static func recorded(_ key: Keyed, in document: LayoutDocument?) -> Set<String> {
        let tabs = document?.workspaces.flatMap { workspace in
            switch key {
            case .tab(let key): workspace.tabs.filter { $0.key == key }
            case .tabs(let keys): workspace.tabs.filter { keys.contains($0.key) }
            case .workspace(let key): workspace.key == key ? workspace.tabs : []
            }
        }
        return Set((tabs ?? []).flatMap(\.terminals).compactMap(\.terminal))
    }

    // A closed pane leaves its machine's document too, or an app that attaches after the server forgets the ended
    // terminal would start it again.
    func closedAddresses(in layout: ServerLayout) -> [String?: Set<String>] {
        let ended = Set(ending.map(\.address))
        var closed: [String?: Set<String>] = [:]
        for held in layout.documents {
            let recorded = held.document.workspaces.flatMap { $0.tabs.flatMap(\.terminals) }.compactMap(\.terminal)
            let addresses = recorded.filter(ended.contains).compactMap {
                LayoutDocument.stored($0, on: held.machine, ids: layout.ids)
            }
            if !addresses.isEmpty { closed[held.machine] = Set(addresses) }
        }
        return closed
    }

    // A workspace whose every tab closes goes too, so the terminals it holds outside a tab close with it.
    private static func members(
        of tabs: [LayoutDocument.Tab], besides closed: Set<UUID> = [], in layout: ServerLayout
    ) -> [ServerTerminal] {
        let addresses = Set(tabs.flatMap(\.terminals).compactMap(\.terminal))
        let keys = Set(tabs.map(\.key))
        let emptied = Set(
            layout.documents.flatMap(\.document.workspaces).filter { workspace in
                !workspace.tabs.isEmpty
                    && workspace.tabs.allSatisfy { keys.contains($0.key) || closed.contains($0.key) }
            }.map(\.key.uuidString))
        return (layout.terminals + layout.offline).filter { terminal in
            addresses.contains(terminal.address)
                || terminal.labels[ServerLabel.tab].map { UUID(uuidString: $0).map(keys.contains) == true } == true
                || terminal.labels[ServerLabel.workspace].map(emptied.contains) == true
        }
    }

    // A helper closes with the pane that ran it, and its own helpers with it, unless it was run to outlive it.
    private static func helpers(of closing: [ServerTerminal], in layout: ServerLayout) -> [ServerTerminal] {
        var ending = Set(closing.map(\.address))
        var found: [ServerTerminal] = []
        var parents = closing
        while !parents.isEmpty {
            let children = (layout.terminals + layout.offline).filter { terminal in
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
