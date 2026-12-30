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

nonisolated extension LayoutDocument.Terminal {
    init(cwd: String?, terminal: String? = nil, pane: Int? = nil, record: PaneRecord?, page: LayoutDocument.Page? = nil)
    {
        var page = page
        page?.parent = record?.parentAddress
        self.init(
            cwd: cwd, terminal: terminal, pane: pane,
            record: record.flatMap { LayoutDocument.Record($0, onServer: terminal != nil) }, page: page)
    }

    // An older app drops the parent address when it writes, so a page showing here keeps the parent it has.
    func pageRecord(replacing shown: PaneRecord? = nil) -> PaneRecord {
        var restored = PaneRecord()
        record?.apply(to: &restored)
        restored.parentAddress = page?.parent
        if restored.parentAddress == nil, restored.parent == nil, let shown {
            restored.parentAddress = shown.parentAddress
            restored.parent = shown.parent
            restored.outlivesParent = shown.outlivesParent
            restored.parentUnconfirmed = shown.parentUnconfirmed
        } else {
            restored.parentUnconfirmed = restored.parentAddress == nil && restored.parent != nil
        }
        return restored
    }
}

nonisolated extension LayoutDocument.Record {
    // Kept until the pane's terminal carries these as labels, so a Mac that stops first loses nothing.
    // A page with a parent address leaves its token out, since an older app closes a page on a token it cannot find.
    init?(_ record: PaneRecord, onServer: Bool = true) {
        let parent = record.parentAddress == nil ? record.parent : nil
        guard record.labelsPending || !onServer, record.name != nil || parent != nil || record.parentAddress != nil
        else { return nil }
        self.init(name: record.name, parent: parent, outlivesParent: record.outlivesParent)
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
        mappingPages(pairedIn: stored) { terminal, page, saved in
            let matches = saved?.page?.matchesSession(of: page) == true
            terminal.page?.sessionState = matches ? saved?.page?.sessionState : nil
        }
    }

    // An older app drops a page's parent when it writes, so the stored copy takes back the one shown here.
    func keepingPageParents(from shown: Self) -> Self {
        mappingPages(pairedIn: shown) { terminal, page, showing in
            guard page.parent == nil, terminal.record?.parent == nil, let parent = showing?.page?.parent else { return }
            terminal.page?.parent = parent
            terminal.record = LayoutDocument.Record(
                name: terminal.record?.name, parent: nil, outlivesParent: showing?.record?.outlivesParent == true)
        }
    }

    private func mappingPages(
        pairedIn other: Self,
        _ change: (inout LayoutDocument.Terminal, LayoutDocument.Page, LayoutDocument.Terminal?) -> Void
    ) -> Self {
        let otherTabs = Dictionary(other.workspaces.flatMap(\.tabs).map { ($0.key, $0) }) { first, _ in first }
        let workspaces = workspaces.map { workspace in
            var workspace = workspace
            workspace.tabs = workspace.tabs.map { tab in
                let pages = otherTabs[tab.key]?.pageTerminalsByToken ?? [:]
                return tab.mapTerminals { terminal in
                    guard let page = terminal.page else { return terminal }
                    var terminal = terminal
                    change(&terminal, page, page.token.flatMap { pages[$0] })
                    return terminal
                }
            }
            return workspace
        }
        return Self(workspaces: workspaces, core: core)
    }
}
