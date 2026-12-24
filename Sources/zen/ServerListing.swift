import ControlProtocol
import Foundation
import LayoutKit
import ServerKit

// `zen list`: the app's view with what each pane's terminal answers, or with no app every machine's layout document
// with its terminals, in one window.
enum ServerListing {
    static func list(_ layout: ServerLayout, view: ViewResult?) -> ListResult {
        guard let view else {
            return ListResult(windows: [ListResult.Window(id: nil, key: nil, workspaces: documented(layout))])
        }
        return ListResult(
            windows: view.windows.map { window in
                ListResult.Window(
                    id: window.id, key: window.key,
                    workspaces: window.workspaces.map { workspace(of: $0, in: layout) })
            })
    }

    // Each connected or offline machine whose workspaces the list leaves out, as a line for standard error.
    static func unlisted(_ layout: ServerLayout) -> [String] {
        let held = Set(layout.documents.compactMap(\.machine))
        let offline = layout.machines.filter { $0.state != "connected" && !held.contains($0.name) }
        let unread = layout.unreadable.keys.map { $0 ?? "This Mac" }.sorted()
        return offline.map { "\($0.name) is not connected, so its workspaces aren't listed." }
            + unread.map { "\($0)'s layout can't be read, so its workspaces aren't listed." }
    }

    private static func workspace(of shown: ViewResult.Workspace, in layout: ServerLayout) -> ListResult.Workspace {
        ListResult.Workspace(
            title: shown.title, folder: shown.folder, machine: shown.machine, configured: shown.configured,
            worktree: shown.worktree, active: shown.active,
            tabs: shown.tabs.map { tab in
                ListResult.Tab(
                    id: tab.id, title: tab.title, active: tab.active,
                    panes: tab.panes.map { pane(of: $0, in: layout) }, size: tab.size)
            })
    }

    private static func pane(of shown: ListResult.Pane, in layout: ServerLayout) -> ListResult.Pane {
        guard let address = shown.address, let terminal = layout.terminals.first(where: { $0.address == address })
        else { return shown }
        return pane(shown, serving: terminal, in: layout)
    }

    // The app's pane, with the process, name and parent its terminal answers.
    static func pane(_ shown: ListResult.Pane, serving terminal: ServerTerminal, in layout: ServerLayout)
        -> ListResult.Pane
    {
        let served = served(terminal, in: layout)
        let token = PaneListing.auxiliaryToken(of: shown, serving: terminal, core: layout.core) ?? served.token
        return shown.overlaying(
            token: token, process: served.process, name: served.name, parent: served.parent,
            parentAddress: served.parentAddress)
    }

    // A terminal zen started that no document holds yet joins the tab its labels name, or a new tab in its workspace,
    // or a workspace titled by its machine, as an app attaching would place it.
    private static func documented(_ layout: ServerLayout) -> [ListResult.Workspace] {
        var unplaced = unplacedTabs(in: layout)
        let workspaces = layout.documents.flatMap { held in
            held.document.workspaces.map { workspace(of: $0, on: held.machine, in: layout, adding: &unplaced) }
        }
        let made = unplaced.filter { $0.made != nil }.map { made in
            (made, [made.tab] + unplaced.filter { $0.made == nil && $0.workspace == made.workspace }.map(\.tab))
        }
        unplaced.removeAll { tab in
            tab.made != nil || made.contains { $0.0.workspace != nil && $0.0.workspace == tab.workspace }
        }
        let machines = unplaced.reduce(into: [String?]()) { if !$0.contains($1.machine) { $0.append($1.machine) } }
        return workspaces
            + made.map { tab, tabs in
                let folder = tab.tab.panes.first?.cwd ?? ""
                let title = tab.made.flatMap { $0.isEmpty ? nil : $0 }
                return ListResult.Workspace(
                    title: title ?? URL(fileURLWithPath: folder).lastPathComponent, folder: folder,
                    machine: tab.machine, configured: false, worktree: nil, active: nil, tabs: tabs)
            }
            + machines.map { machine in
                let tabs = unplaced.filter { $0.machine == machine }.map(\.tab)
                return ListResult.Workspace(
                    title: machine ?? "This Mac", folder: tabs.first?.panes.first?.cwd ?? "", machine: machine,
                    configured: false, worktree: nil, active: nil, tabs: tabs)
            }
    }

    private struct UnplacedTab {
        var tab: ListResult.Tab
        let workspace: String?
        let machine: String?
        // A `workspace` placement's title, empty when it has none: the workspace its first app makes.
        var made: String?
    }

    private static func unplacedTabs(in layout: ServerLayout) -> [UnplacedTab] {
        let placed = Set(
            layout.documents.flatMap { held in
                held.document.workspaces.flatMap { $0.tabs.flatMap(\.terminals) }.compactMap(\.terminal)
            })
        let started = layout.terminals.filter {
            $0.isLive && $0.labels[ServerLabel.place] != nil && !placed.contains($0.address)
        }
        let keys = started.reduce(into: [String]()) { keys, terminal in
            let key = terminal.labels[ServerLabel.tab] ?? terminal.address
            if !keys.contains(key) { keys.append(key) }
        }
        return keys.map { key in
            let terminals = started.filter { ($0.labels[ServerLabel.tab] ?? $0.address) == key }
            let panes = terminals.map { terminal in
                served(
                    terminal, in: layout,
                    placement: PaneListing.Placement(float: terminal.labels[ServerLabel.place] == "float"))
            }
            return UnplacedTab(
                tab: ListResult.Tab(id: key, title: title(named: nil, panes: panes), active: nil, panes: panes),
                workspace: terminals.first?.labels[ServerLabel.workspace],
                machine: terminals.first.flatMap { TerminalAddress.machine(of: $0.address) },
                made: terminals.first.flatMap { terminal in
                    terminal.labels[ServerLabel.place] == "workspace" ? terminal.labels[ServerLabel.title] ?? "" : nil
                })
        }
    }

    private static func workspace(
        of workspace: LayoutDocument.Workspace, on machine: String?, in layout: ServerLayout,
        adding unplaced: inout [UnplacedTab]
    ) -> ListResult.Workspace {
        var tabs = workspace.tabs.map { tab in
            var panes = panes(of: tab, in: layout)
            if let joining = unplaced.firstIndex(where: { $0.tab.id == tab.key.uuidString && $0.machine == machine }) {
                panes += unplaced.remove(at: joining).tab.panes
            }
            return ListResult.Tab(
                id: tab.key.uuidString, title: title(named: tab.name, panes: panes), active: nil, panes: panes)
        }
        let key = workspace.key.uuidString
        tabs += unplaced.filter { $0.workspace == key && $0.machine == machine }.map(\.tab)
        unplaced.removeAll { $0.workspace == key && $0.machine == machine }
        return ListResult.Workspace(
            title: ServerLayout.title(of: workspace), folder: workspace.folder, machine: machine,
            configured: workspace.configured,
            worktree: workspace.worktree.map { ListResult.Worktree(name: $0.name, parent: $0.parentFolder) },
            active: nil, tabs: tabs)
    }

    // The app titles a tab by its focused pane, which only the app knows, so with no app the first pane stands in.
    private static func title(named name: String?, panes: [ListResult.Pane]) -> String {
        if let name { return name }
        guard let first = panes.first else { return "" }
        if !first.title.isEmpty { return first.title }
        return first.cwd.map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
    }

    private static func panes(of tab: LayoutDocument.Tab, in layout: ServerLayout) -> [ListResult.Pane] {
        let named = tab.name != nil
        let placed: [(LayoutDocument.Terminal, PaneListing.Placement)] =
            tab.panes.terminals.map { ($0, PaneListing.Placement(tabNamed: named)) }
            + [(tab.drawers.bottom, ListResult.Drawer.bottom), (tab.drawers.right, .right)].compactMap { pane, edge in
                pane.map { ($0, PaneListing.Placement(drawer: edge, tabNamed: named)) }
            }
            + ([tab.scratch].compactMap(\.self) + tab.floats.map(\.pane)).map {
                ($0, PaneListing.Placement(float: true, tabNamed: named))
            }
        return placed.map { pane(of: $0, placement: $1, in: layout) }
    }

    private static func pane(
        of stored: LayoutDocument.Terminal, placement: PaneListing.Placement, in layout: ServerLayout
    ) -> ListResult.Pane {
        if let address = stored.terminal, let terminal = layout.terminals.first(where: { $0.address == address }) {
            return served(terminal, in: layout, placement: placement)
        }
        return ListResult.Pane(
            token: nil, address: stored.terminal, drawer: placement.drawer, float: placement.float ? true : nil,
            title: "", cwd: stored.page == nil ? stored.cwd : nil, busy: false, agent: nil, name: stored.record?.name,
            tabNamed: placement.tabNamed ? true : nil, kind: stored.page.map { _ in Page.kind },
            url: stored.page?.url,
            file: stored.page.flatMap { URL(string: $0.url) }.flatMap { $0.isFileURL ? $0.path : nil })
    }

    // A terminal as a pane, with its parent here or on a Mac that added this machine.
    static func served(
        _ terminal: ServerTerminal, in layout: ServerLayout, placement: PaneListing.Placement = PaneListing.Placement()
    ) -> ListResult.Pane {
        PaneListing.pane(
            of: terminal, startedOn: layout.core, parent: parent(of: terminal, in: layout),
            awayParent: layout.awayParent(of: terminal), placement: placement)
    }

    static func parent(of terminal: ServerTerminal, in layout: ServerLayout) -> ServerTerminal? {
        guard terminal.labels[ServerLabel.parent] != nil else { return nil }
        return layout.terminals.first { layout.isChild(terminal, of: $0) }
    }
}
