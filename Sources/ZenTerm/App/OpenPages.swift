import AppKit
import PageKit
import TabKit
import TerminalKit

// The pages open across the app's windows, as a page's address list offers them.
@MainActor
enum OpenPages {
    static func connect(_ tab: TabController, id: TabID, in window: WindowController) {
        let windows = { [weak window] in window?.controlCoordinator.familyWindows ?? [] }
        tab.openPagesElsewhere = { [weak tab] in outside(tab, in: windows()) }
        tab.onFocusOpenPage = { focus($0, in: windows()) }
        tab.onOpenRecentPage = { [weak window] recent in window.map { open(recent, from: $0) } }
        tab.onOpenLinkInNewTab = { [weak window] link in window.map { open(link, fromPageIn: id, of: $0) } }
        tab.refusesSplit = { [weak window] in
            window.map { $0.offline.refuses($0.workspace(of: id), .split) } ?? true
        }
        tab.scratchToken = { [weak window] in window?.floats.scratchToken(of: $0) }
        tab.onScratchPageChanged = { [weak window] in window?.floats.scratchPageChanged($0) }
        tab.onPageMessage = { [weak window] page, json in
            await PageMessageDelivery.deliver(json, from: page, in: window)
        }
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
        open(recent.address.absoluteString, on: recent.machine, from: window)
    }

    private static func open(_ address: String, on machine: String?, from window: WindowController) {
        let others = window.controlCoordinator.familyWindows.filter { $0 !== window }
        for holder in [window] + others {
            guard let workspace = holder.workspaces.first(where: { $0.machineID == machine }) else { continue }
            guard !window.offline.refuses(workspace, .openTab) else { return }
            openTab(of: address, in: workspace, of: holder).map { holder.focusPage($0.pane, in: $0.tab) }
            if !holder.window.isKeyWindow { holder.window.makeKeyAndOrderFront(nil) }
            return
        }
        window.workspacesCoordinator.openWorkspace(on: machine, config: nil) { [weak window] workspace in
            guard let window else { return }
            openTab(of: address, in: workspace, of: window).map { workspace.select($0.tab) }
        }
    }

    // In a new tab of the clicked pane's workspace, as the person's own page. A float's program can run on a machine its
    // workspace is not on, and a loopback page or a file there has to load from the program's machine. So does any page
    // clicked in a float over an empty machine, which has no workspace to hold it.
    static func open(
        _ link: URL, on linkMachine: String?, clickedIn surface: TerminalSurface, of window: WindowController
    ) {
        guard let workspace = workspace(showing: surface, in: window) else { return }
        guard workspace.activeID != nil, reaches(link, on: linkMachine, from: workspace.machineID) else {
            let machine = linkMachine.map { name in
                window.listMachines?().first { $0.name == name }?.id ?? name
            }
            return open(link.absoluteString, on: machine, from: window)
        }
        guard !window.offline.refuses(workspace, .openTab) else { return }
        openTab(of: link.absoluteString, in: workspace, of: window).map { window.focusPage($0.pane, in: $0.tab) }
    }

    // Nil once the surface's pane or its window has closed.
    static func workspace(showing surface: TerminalSurface, in window: WindowController) -> WorkspaceController? {
        guard !window.didTearDown else { return nil }
        if let holder = window.workspaces.first(where: { $0.allSurfaces.contains { $0 === surface } }) { return holder }
        return window.floats.allSurfaces.contains { $0 === surface } ? window.activeWorkspace : nil
    }

    // In a new tab of the page's workspace, so a machine's link loads from that machine.
    private static func open(_ link: URL, fromPageIn tab: TabID, of window: WindowController) {
        guard let workspace = window.workspace(of: tab), !window.offline.refuses(workspace, .openTab) else { return }
        openTab(of: link.absoluteString, in: workspace, of: window).map { window.focusPage($0.pane, in: $0.tab) }
    }

    static func reaches(_ link: URL, on machine: String?, from machineID: String?) -> Bool {
        !(link.isFileURL || PageAddress.isLoopback(link))
            || machineID.map(MachineNames.name) == machine.map(MachineNames.name)
    }

    private static func openTab(
        of address: String, in workspace: WorkspaceController, of window: WindowController
    ) -> (tab: TabID, pane: Int)? {
        window.openPageTab(
            in: workspace.id, page: .init(address: address),
            cwd: workspace.folder)
    }
}
