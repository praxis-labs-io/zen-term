import AppKit

// The web panes open across the app's windows, as a web pane's address list offers them.
@MainActor
enum OpenPages {
    static func connect(_ tab: TabController, in window: WindowController) {
        let windows = { [weak window] in window?.controlCoordinator.familyWindows ?? [] }
        tab.openPagesElsewhere = { [weak tab] in outside(tab, in: windows()) }
        tab.onFocusOpenPage = { focus($0, in: windows()) }
        tab.onOpenRecentPage = { [weak window] recent in window.map { open(recent, from: $0) } }
    }

    static func outside(_ tab: TabController?, in windows: [WindowController]) -> [PageAddressList.OpenPage] {
        windows.flatMap { window in
            window.pages().compactMap { place -> PageAddressList.OpenPage? in
                guard let controller = window.controller(place.tab), controller !== tab, let page = place.page.page
                else { return nil }
                return PageAddressList.OpenPage(
                    token: place.page.token, title: page.title, url: page.url, file: page.source,
                    contentType: page.contentType, favicon: page.favicon,
                    workspace: window.workspaceName(of: place.tab) ?? "", folder: controller.openedCWD,
                    machine: page.tunnel?.machine)
            }
        }
    }

    static func focus(_ token: Int, in windows: [WindowController]) {
        for window in windows {
            guard let place = window.page(token: token) else { continue }
            window.focusPage(token, in: place.tab)
            if !window.window.isKeyWindow { window.window.makeKeyAndOrderFront(nil) }
            return
        }
    }

    // In a new tab of a workspace on the page's machine, opening one there when no window has it.
    static func open(_ recent: RecentPage, from window: WindowController) {
        let others = window.controlCoordinator.familyWindows.filter { $0 !== window }
        for holder in [window] + others {
            guard let workspace = holder.workspaces.first(where: { $0.machineID == recent.machine }) else { continue }
            open(recent, in: workspace.id, of: holder)
            if !holder.window.isKeyWindow { holder.window.makeKeyAndOrderFront(nil) }
            return
        }
        window.workspacesCoordinator.openWorkspace(on: recent.machine, config: nil) { [weak window] opened in
            guard let window else { return }
            open(recent, in: opened, of: window)
        }
    }

    private static func open(_ recent: RecentPage, in workspace: WorkspaceID, of window: WindowController) {
        let folder = window.workspaces.first { $0.id == workspace }?.folder
        let opened = window.openPageTab(
            in: workspace, address: recent.address.absoluteString, cwd: folder, record: PaneRecord())
        opened.map { window.focusPage($0.pane, in: $0.tab) }
    }
}
