import LayoutKit
import ServerKit
import TerminalKit

extension LayoutDocument {
    // A pane another Mac added keeps the token its terminal's label carries, the one that Mac gave it.
    func takingTokens(from live: [LiveTerminal]) -> LayoutDocument {
        let tokens = Dictionary(
            live.compactMap { terminal in
                terminal.labels[ServerLabel.pane].flatMap(Int.init).map { (terminal.address, $0) }
            }
        ) { first, _ in first }
        return mappingTerminals(core: core) { terminal in
            var terminal = terminal
            if terminal.pane == nil, let address = terminal.terminal { terminal.pane = tokens[address] }
            return terminal
        }
    }
}

extension LayoutDocument.Terminal {
    init(cwd: String?, terminal: String? = nil, pane: Int? = nil, record: PaneRecord?, page: LayoutDocument.Page? = nil)
    {
        self.init(
            cwd: cwd, terminal: terminal, pane: pane,
            record: record.flatMap { LayoutDocument.Record($0, onServer: terminal != nil) }, page: page)
    }
}

extension LayoutDocument.Record {
    // Kept until the pane's terminal carries these as labels, so a Mac that stops first loses nothing.
    init?(_ record: PaneRecord, onServer: Bool = true) {
        guard record.labelsPending || !onServer, record.name != nil || record.parent != nil else { return nil }
        self.init(name: record.name, parent: record.parent, outlivesParent: record.outlivesParent)
    }

    func apply(to record: inout PaneRecord) {
        record.name = name
        record.parent = parent
        record.outlivesParent = outlivesParent
        record.labelsPending = true
    }
}

nonisolated extension LayoutDocument.Terminal {
    var withoutPageSessionState: Self {
        var terminal = self
        terminal.page?.sessionState = nil
        return terminal
    }
}

nonisolated extension LayoutDocument.Page {
    func matchesSession(of page: Self) -> Bool { url == page.url && agentID == page.agentID }
}

nonisolated extension LayoutDocument.Tab {
    var withoutPageSessionStates: Self {
        mapTerminals(\.withoutPageSessionState)
    }

    var pageTerminalsByToken: [Int: LayoutDocument.Terminal] {
        Dictionary(
            terminals.compactMap { terminal in terminal.page?.token.map { ($0, terminal) } }
        ) { first, _ in first }
    }

    var pagesByToken: [Int: LayoutDocument.Page] { pageTerminalsByToken.compactMapValues(\.page) }
}

nonisolated extension LayoutDocument {
    var withoutPageSessionStates: Self {
        let workspaces = workspaces.map { workspace in
            var workspace = workspace
            workspace.tabs = workspace.tabs.map(\.withoutPageSessionStates)
            return workspace
        }
        return Self(workspaces: workspaces, core: core)
    }

    func limitingPageSessionStateBytes(to bytes: Int) -> Self {
        var remaining = bytes
        return mappingTerminals(core: core) { terminal in
            guard let state = terminal.page?.sessionState else { return terminal }
            if state.count <= remaining {
                remaining -= state.count
                return terminal
            }
            var terminal = terminal
            terminal.page?.sessionState = nil
            return terminal
        }
    }

    func takingPageSessionStates(from stored: Self) -> Self {
        let storedTabs = Dictionary(stored.workspaces.flatMap(\.tabs).map { ($0.key, $0) }) { first, _ in first }
        let workspaces = workspaces.map { workspace in
            var workspace = workspace
            workspace.tabs = workspace.tabs.map { tab in
                let pages = storedTabs[tab.key]?.pagesByToken ?? [:]
                return tab.mapTerminals { terminal in
                    guard let page = terminal.page else { return terminal }
                    let saved = page.token.flatMap { pages[$0] }
                    var terminal = terminal
                    terminal.page?.sessionState = saved?.matchesSession(of: page) == true ? saved?.sessionState : nil
                    return terminal
                }
            }
            return workspace
        }
        return Self(workspaces: workspaces, core: core)
    }
}
