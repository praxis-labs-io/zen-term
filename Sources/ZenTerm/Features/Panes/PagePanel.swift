import AppKit
import AppLog
import LayoutKit
import PageKit

// The panel a page shows in, as a pane or a drawer: its header, its address field and the host around its view.
struct PagePanel {
    let controls: [PaneHeader.Control]
    // The tab's folder, which the header's file address reads relative to.
    let workspace: URL?
    // The folder a typed file address reads against.
    let folder: () -> URL?
    let openPages: () -> [PageAddressList.OpenPage]
    let recent: PageHistory
    let focusOpenPage: (Int) -> Void
    let openRecentPage: (RecentPage) -> Void
    let onControl: (PaneHeader.Control) -> Void
    let onAddressBegin: () -> Void
    let onFocusRequest: () -> Void

    func header(for page: PageSurface) -> PaneHeader {
        let header = PaneHeader(
            content: PaneCanvasController.pageHeaderContent(page, workspace: workspace), controls: controls,
            onControl: { [weak page, onControl] control in
                onControl(control)
                switch control {
                case .back: page?.goBack()
                case .reload: page?.reload()
                default: break
                }
            })
        header.onAddressSubmit = { [weak page, folder] typed in
            guard let page else { return false }
            do {
                try page.load(typed, folder: folder())
                return true
            } catch {
                return false
            }
        }
        header.onAddressBegin = onAddressBegin
        header.listAddresses(
            of: page, workspace: workspace, openPages: openPages, recent: recent, focus: focusOpenPage,
            open: openRecentPage)
        header.onAddressEnd = { [weak page] in page?.focus() }
        Self.refresh(header, showing: page, workspace: workspace)
        return header
    }

    func host(for page: PageSurface, movePane: @escaping () -> Void) -> PanelHostView {
        let header = header(for: page)
        PaneMenu.attach(to: header) { [weak page] header in
            PaneMenu.groups(
                of: header, lead: PaneMenu.page(offering: page?.actions ?? []) { [weak page] in page?.perform($0) },
                movePane: movePane)
        }
        let host = PanelHostView(content: page.view, header: header, onFocusRequest: onFocusRequest)
        host.onThemeChange = { [weak page] in page?.theme = PageTheme.variables() }
        return host
    }

    static func refresh(_ header: PaneHeader, showing page: PageSurface, workspace: URL?) {
        header.content = PaneCanvasController.pageHeaderContent(page, workspace: workspace)
        header.setEnabled(page.canGoBack, .back)
    }
}

extension PageSurface {
    // `stored` is what a restored page comes back to: its history and scroll, beneath its last image.
    func start(
        loading address: String, in folder: URL?, restoring stored: LayoutDocument.Page?, token: Int,
        on machine: ShellMachine, images: PageImageStore
    ) {
        view.wantsLayer = true
        view.layer?.cornerRadius = ChromeMetrics.Radius.control
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        theme = PageTheme.variables()
        tunnel = machine.name.map { PageForwards.shared.tunnel(on: $0) }
        agentNavigation = stored?.agentNavigation.map { PageAgentNavigation(id: $0.id, url: $0.url) }
        if stored != nil { prepareCover { await images.image(for: token) } }
        if !restore(address, folder: folder, from: stored) { try? load(address, folder: folder) }
    }

    private func restore(_ address: String, folder: URL?, from stored: LayoutDocument.Page?) -> Bool {
        guard let stored, stored.sessionState != nil || stored.servedFolders != nil,
            let url = try? PageAddress.url(from: address, folder: folder, local: tunnel == nil)
        else { return false }
        restore(stored.sessionState, else: url, serving: stored.servedFolders ?? [:]) {
            Log.warning(
                "WebKit refused a \(stored.sessionState?.count ?? 0) byte session state, so the page loads "
                    + "its URL without its history or scroll",
                category: .surface)
        }
        return true
    }

    // A blank page stores an empty URL, so it restores as a blank page rather than a shell.
    func stored(token: Int?) -> LayoutDocument.Page {
        LayoutDocument.Page(
            url: savedAddress?.absoluteString ?? "", token: token, sessionState: sessionState,
            servedFolders: servedFolders.isEmpty ? nil : servedFolders, agentID: agentID,
            agentNavigation: agentNavigation.map { LayoutDocument.AgentNavigation(id: $0.id, url: $0.url) })
    }

    // Loads an agent's navigation this page has not made, under its own id, so no Mac answers another's load with one.
    @discardableResult
    func follow(_ stored: LayoutDocument.Page) -> Bool {
        guard agentID == stored.agentID, let navigation = stored.agentNavigation, navigation.id != agentNavigation?.id
        else { return false }
        load(PageAgentNavigation(id: navigation.id, url: navigation.url), followed: true)
        return true
    }
}
