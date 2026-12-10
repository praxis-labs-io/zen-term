import ControlProtocol
import Foundation
import LayoutKit
import ServerKit

// `zen list`: the app's view with what each pane's terminal answers, or with no app every machine's layout document
// with its terminals, in one window.
enum ServerListing {
    static func list(_ layout: ServerLayout, view: ViewResult?) -> ListResult {
        guard let view else {
            return ListResult(windows: [
                ListResult.Window(
                    id: nil, key: nil,
                    workspaces: layout.documents.flatMap { held in
                        held.document.workspaces.map { workspace(of: $0, on: held.machine, in: layout) }
                    })
            ])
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

    static func caller(_ layout: ServerLayout) -> String? {
        layout.callerTerminal.map { PaneListing.pane(of: $0, startedOn: layout.core).argument }
    }

    private static func workspace(of shown: ViewResult.Workspace, in layout: ServerLayout) -> ListResult.Workspace {
        ListResult.Workspace(
            title: shown.title, folder: shown.folder, machine: shown.machine, configured: shown.configured,
            worktree: shown.worktree, active: shown.active,
            tabs: shown.tabs.map { tab in
                ListResult.Tab(
                    id: tab.id, title: tab.title, active: tab.active,
                    panes: tab.panes.map { pane(of: $0, in: layout) })
            })
    }

    private static func pane(of shown: ListResult.Pane, in layout: ServerLayout) -> ListResult.Pane {
        guard let address = shown.address, let terminal = layout.terminals.first(where: { $0.address == address })
        else { return shown }
        return pane(
            shown,
            serving: PaneListing.pane(of: terminal, startedOn: layout.core, parent: parent(of: terminal, in: layout)))
    }

    // The app's pane, with the process, name and parent its terminal answers.
    // The server's token stands, so a number the listing shows resolves to the pane it is listed on.
    static func pane(_ shown: ListResult.Pane, serving served: ListResult.Pane) -> ListResult.Pane {
        shown.overlaying(
            token: served.token, process: served.process, name: served.name, parent: served.parent,
            parentAddress: served.parentAddress)
    }

    private static func workspace(
        of workspace: LayoutDocument.Workspace, on machine: String?, in layout: ServerLayout
    ) -> ListResult.Workspace {
        ListResult.Workspace(
            title: ServerLayout.title(of: workspace), folder: workspace.folder, machine: machine,
            configured: workspace.configured,
            worktree: workspace.worktree.map { ListResult.Worktree(name: $0.name, parent: $0.parentFolder) },
            active: nil,
            tabs: workspace.tabs.map { tab in
                let panes = panes(of: tab, in: layout)
                return ListResult.Tab(
                    id: tab.key.uuidString, title: title(of: tab, panes: panes), active: nil, panes: panes)
            })
    }

    // The app titles a tab by its focused pane, which only the app knows, so with no app the first pane stands in.
    private static func title(of tab: LayoutDocument.Tab, panes: [ListResult.Pane]) -> String {
        if let name = tab.name { return name }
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
            + tab.floats.map { ($0.pane, PaneListing.Placement(float: true, tabNamed: named)) }
        return placed.map { pane(of: $0, placement: $1, in: layout) }
    }

    private static func pane(
        of stored: LayoutDocument.Terminal, placement: PaneListing.Placement, in layout: ServerLayout
    ) -> ListResult.Pane {
        if let address = stored.terminal, let terminal = layout.terminals.first(where: { $0.address == address }) {
            return PaneListing.pane(
                of: terminal, startedOn: layout.core, parent: parent(of: terminal, in: layout), placement: placement)
        }
        return ListResult.Pane(
            token: nil, address: stored.terminal, drawer: placement.drawer, float: placement.float ? true : nil,
            title: "", cwd: stored.cwd, busy: false, agent: nil, name: stored.record?.name,
            tabNamed: placement.tabNamed ? true : nil)
    }

    static func parent(of terminal: ServerTerminal, in layout: ServerLayout) -> ServerTerminal? {
        guard terminal.labels[ServerLabel.parent] != nil else { return nil }
        return layout.terminals.first { layout.isChild(terminal, of: $0) }
    }
}
