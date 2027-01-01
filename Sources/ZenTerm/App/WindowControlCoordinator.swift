import AppKit
import ControlProtocol
import LayoutKit
import PageKit
import PaneKit
import ServerKit
import TabKit
import TerminalKit
import WorktreeKit

@MainActor
final class WindowControlCoordinator {
    private unowned let owner: WindowController
    private let reattachments: PaneReattachments
    private let docks = PaneParentRequests<FloatDock.Refusal?>()

    // Another writer's document says which panes leave, so a parent it removes never closes the children it keeps.
    var appliesElsewhere = false

    init(owner: WindowController, reattachments: PaneReattachments) {
        self.owner = owner
        self.reattachments = reattachments
    }

    // Scratch is recorded in the layout, and a page in it answers to its tab.
    func wireScratch(_ floats: ToolFloatController) {
        floats.scratchTab = { [weak owner] in owner?.controller($0) }
        floats.onScratchChanged = { [weak owner] in owner?.onLayoutChanged?() }
        floats.onScratchPageReleased = { [weak self] in self?.paneTokensReleased([$0]) }
        floats.paneHeaderContent = { [weak self] in self?.floatPaneHeader($0, $1) }
    }

    private func floatPaneHeader(_ id: SurfaceID, _ surface: TerminalSurface) -> PaneHeader.Content? {
        guard let found = pane(where: { $0.surfaceID == id }) else { return nil }
        return PaneHeader.Content(
            named: found.pane.record.name, running: AgentPanes.running(id, surface, in: owner.attentionCoordinator),
            on: surface, directory: found.pane.cwd)
    }

    func configuredWorkspace(at path: URL) -> WorkspaceController? {
        owner.workspaces.first { $0.isConfiguredHere(at: path) }
    }

    func workspace(id: WorkspaceID) -> WorkspaceController? { owner.workspaces.first { $0.id == id } }

    // A tab's callbacks outlive its workspace being active, so every lookup by id searches all of them.
    func workspace(of tab: TabID) -> WorkspaceController? {
        owner.workspaces.first { $0.tabIDs.contains(tab) }
    }

    func listing() -> ViewResult.Window {
        let order = owner.order
        let byID = Dictionary(uniqueKeysWithValues: owner.workspaces.map { ($0.id, $0) })
        return ViewResult.Window(
            id: ControlAddress.window(owner.windowID), key: owner.window.isKeyWindow,
            workspaces: order.navigableWorkspaces.compactMap { byID[$0] }.map(listing(of:)))
    }

    private func listing(of workspace: WorkspaceController) -> ViewResult.Workspace {
        let tabs = workspace.tabIDs.compactMap { id -> ViewResult.Tab? in
            guard let tab = workspace.controller(id) else { return nil }
            owner.layOutUnmounted(tab)
            let geometry = tab.geometry(shownFloat: owner.floats.shownPaneSurface)
            return ViewResult.Tab(
                key: tab.key, id: ControlAddress.tab(window: owner.windowID, tab: id.raw), title: owner.title(of: id),
                active: id == workspace.activeID,
                panes: (panes(in: id, of: tab) + pages(in: id, of: tab)).map {
                    listing(of: $0, tabNamed: tab.pinnedTitle != nil)
                }
                .map(geometry.placing),
                environment: tab.workspaceEnv.isEmpty ? nil : tab.workspaceEnv, size: geometry.size)
        }
        return ViewResult.Workspace(
            key: workspace.key, title: workspace.name, folder: workspace.folder.path,
            machine: workspace.machineID.map(MachineNames.name), configured: workspace.isConfigured,
            worktree: workspace.origin.map { ListResult.Worktree(name: $0.name, parent: $0.parent.path.path) },
            active: workspace === owner.activeWorkspace, tabs: tabs)
    }

    func listing(of pane: PaneHandle, in tab: TabID) -> ListResult.Pane {
        listing(of: pane, tabNamed: owner.controller(tab)?.pinnedTitle != nil)
    }

    // A page has no folder, program or agent, and its tab's name says nothing about it.
    private func listing(of pane: PaneHandle, tabNamed: Bool) -> ListResult.Pane {
        let parent = pane.record.parent.flatMap { NavRegistry.shared.isLive(token: $0) ? $0 : nil }
        let parentAddress = parent.flatMap(familyPane(token:))?.pane.surface.flatMap {
            owner.terminalServer?.address(of: $0)
        }
        let float: Bool? = pane.location == .float || pane.location == .scratch ? true : nil
        switch pane.content {
        case .terminal(let surface):
            return ListResult.Pane(
                token: pane.token, address: owner.terminalServer?.address(of: surface),
                drawer: pane.drawer.map(ListResult.drawer), float: float, title: surface.title, cwd: pane.cwd?.path,
                busy: surface.isBusy, process: ListResult.process(of: surface),
                agent: pane.surfaceID.flatMap(owner.attentionCoordinator.agentListing(for:)), name: pane.record.name,
                parent: parent, parentAddress: parentAddress, tabNamed: tabNamed ? true : nil)
        case .page(let page):
            return ListResult.Pane(
                token: pane.token, drawer: pane.drawer.map(ListResult.drawer), float: float, title: page.title,
                cwd: nil, busy: false, agent: nil, name: pane.record.name, parent: parent,
                parentAddress: parentAddress, kind: "page", url: page.url?.absoluteString,
                file: page.source?.path, viewport: page.viewport.map(ListResult.Size.init))
        }
    }

    func pane(token: Int) -> (tab: TabID, pane: PaneHandle)? { pane { $0.token == token } }

    private var tabs: [(id: TabID, tab: TabController)] {
        owner.workspaces.flatMap { workspace in
            workspace.tabIDs.compactMap { id in workspace.controller(id).map { (id, $0) } }
        }
    }

    func pane(where matches: (PaneHandle) -> Bool) -> (tab: TabID, pane: PaneHandle)? {
        for tab in tabs { if let pane = panes(in: tab.id, of: tab.tab).first(where: matches) { return (tab.id, pane) } }
        return nil
    }

    func panes(in id: TabID, of tab: TabController?) -> [PaneHandle] {
        (tab?.paneHandles ?? []) + [owner.floats.scratch(in: id)].compactMap(\.self).filter { $0.surface != nil }
    }

    private func pages(in id: TabID, of tab: TabController) -> [PaneHandle] {
        (tab.pageHandles + [owner.floats.scratch(in: id)].compactMap(\.self).filter { $0.page != nil }).map { page in
            var page = page
            page.record = page.record.followingParent { owner.terminalServer?.paneToken(showing: $0) }
            return page
        }
    }

    func panes(childOf parent: Int) -> [(tab: TabID, pane: PaneHandle)] {
        tabs.flatMap { tab in panes(in: tab.id, of: tab.tab).filter { $0.record.parent == parent }.map { (tab.id, $0) }
        }
    }

    func panes(named name: String) -> [(tab: TabID, pane: PaneHandle)] {
        tabs.flatMap { tab in panes(in: tab.id, of: tab.tab).filter { $0.record.name == name }.map { (tab.id, $0) } }
    }

    func updateRecord(pane token: Int, _ change: (inout PaneRecord) -> Void) {
        guard let (tab, _) = pane(token: token) else { return }
        if owner.floats.scratch(in: tab)?.token == token {
            owner.floats.updateScratchRecord(in: tab, change)
        } else {
            owner.controller(tab)?.updateRecord(pane: token, change)
        }
        owner.attentionCoordinator.renderAgents()
    }

    func listing(of id: WorkspaceID) -> ViewResult.Workspace? {
        workspace(id: id).map(listing(of:))
    }

    func agentPane(atOrAbove token: Int) -> Int? {
        AgentLineage.agentPane(atOrAbove: token, pane: lineagePane(token:))
    }

    private func lineagePane(token: Int) -> (parent: Int?, runsAgent: Bool)? {
        familyPane(token: token).map { ($0.pane.record.parent, $0.window.runsAgent($0.pane)) }
    }

    func familyPlace(token: Int) -> (window: WindowController, tab: TabID)? {
        for window in familyWindows {
            if let found = window.pane(token: token) { return (window, found.tab) }
        }
        return nil
    }

    private func familyPane(token: Int) -> (window: WindowController, pane: PaneHandle)? {
        for window in familyWindows {
            if let found = window.pane(token: token) { return (window, found.pane) }
        }
        return nil
    }

    func page(token: Int) -> (tab: TabID, page: PaneHandle)? {
        pages().first { $0.page.token == token }
    }

    func pages() -> [(tab: TabID, page: PaneHandle)] {
        tabs.flatMap { tab in pages(in: tab.id, of: tab.tab).map { (tab.id, $0) } }
    }

    func tabsClosing(atPath path: URL) -> [TabID] {
        owner.allTabIDs.filter { isClosedByRemoval($0, atPath: path) }
    }

    func closedByRemoval(atPath path: URL) -> ClosedByRemoval {
        let children = removalStakes(atPath: path)
        if children.closesWindow { return ClosedByRemoval(thisWindow: true) }
        var closed = ClosedByRemoval(stopping: children.names)
        var emptied = 0
        for workspace in owner.workspaces {
            let inside = workspace.tabIDs.filter { isClosedByRemoval($0, atPath: path) }.count
            guard inside > 0 else { continue }
            if inside == workspace.tabIDs.count {
                closed.workspaces.append(workspace.name)
                emptied += 1
            } else {
                closed.tabs += inside
            }
        }
        return emptied == owner.workspaces.count ? ClosedByRemoval(thisWindow: true, stopping: children.names) : closed
    }

    func isClosedByRemoval(_ id: TabID, atPath path: URL) -> Bool {
        workspace(of: id)?.isClosedByRemoval(of: path, tabFolder: owner.controller(id)?.openedCWD) ?? false
    }

    func closeStakes(tab id: TabID, sparingWorkOf spared: Int? = nil, leaving: Set<Int> = []) -> CloseStakes? {
        guard let workspace = workspace(of: id), let tab = owner.controller(id) else { return nil }
        let children = childStakes(closing: [id], sparingWorkOf: spared, leaving: leaving)
        let closesWindow = workspace.tabIDs.count == 1 && owner.holdsOneWorkspace || children.closesWindow
        let busy = tab.paneHandles.filter {
            $0.surface?.isBusy == true && $0.token != spared && !leaving.contains($0.token)
        }
        let whole = spared == nil && leaving.isEmpty
        let running = whole ? isRunning(tab: id) : !busy.isEmpty || owner.floats.hasBusyInScope(id)
        return CloseStakes(
            closesWindow: closesWindow, closesOtherWindows: children.otherWindows.count,
            isRunning: running || children.isRunning,
            panes: busy.map { listing(of: $0, tabNamed: tab.pinnedTitle != nil) }
                + children.listings,
            floats: owner.floats.runningTitles(scope: id) + children.floatTitles
                + (closesWindow ? owner.floats.runningTitles(scope: nil) : []))
    }

    func closeStakes(workspace id: WorkspaceID) -> CloseStakes? {
        guard let workspace = workspace(id: id) else { return nil }
        let children = childStakes(closing: Set(workspace.tabIDs))
        let closesWindow = owner.holdsOneWorkspace || children.closesWindow
        let tabs = workspace.tabIDs.compactMap(workspace.controller)
        return CloseStakes(
            closesWindow: closesWindow, closesOtherWindows: children.otherWindows.count,
            isRunning: isRunning(workspace: workspace) || children.isRunning,
            panes: tabs.flatMap { tab in
                tab.paneHandles.filter { $0.surface?.isBusy == true }.map {
                    listing(of: $0, tabNamed: tab.pinnedTitle != nil)
                }
            }
                + children.listings,
            floats: workspace.tabIDs.flatMap { owner.floats.runningTitles(scope: $0) } + children.floatTitles
                + (closesWindow ? owner.floats.runningTitles(scope: nil) : []))
    }

    func closeStakes(closingTabOf tab: TabID) -> CloseStakes? {
        owner.controller(tab)?.isSinglePane == true ? closeStakes(tab: tab) : nil
    }

    func closeStakes(pane: PaneHandle, in tab: TabID, closedByItsParent: Bool = false) -> CloseStakes? {
        guard let c = owner.controller(tab) else { return nil }
        let spared = closedByItsParent ? pane.token : nil
        if c.isSinglePane, pane.location == .tree { return closeStakes(tab: tab, sparingWorkOf: spared) }
        let busy = !closedByItsParent && pane.surface?.isBusy == true
        let children = childStakes(closing: [], panes: [pane.token], sparingWorkOf: spared)
        return CloseStakes(
            closesWindow: children.closesWindow, closesOtherWindows: children.otherWindows.count,
            isRunning: busy || children.isRunning,
            panes: (busy ? [listing(of: pane, in: tab)] : [])
                + children.listings,
            floats: children.floatTitles + (children.closesWindow ? owner.floats.runningTitles(scope: nil) : []))
    }

    var familyWindows: [WindowController] {
        let windows = owner.appWindows?() ?? []
        return windows.contains { $0 === owner } ? windows : [owner] + windows
    }

    func childStakes(
        closing tabs: Set<TabID>, panes: Set<Int> = [], sparingWorkOf spared: Int? = nil, leaving: Set<Int> = []
    ) -> ChildStakes {
        let closing = Set(tabs.map { FamilyStakes.Tab(window: owner.windowID, tab: $0) })
        return ChildStakes.compute(
            windows: familyWindows, owner: owner, closing: closing, panes: panes, sparingWorkOf: spared,
            leaving: leaving)
    }

    // Every window's tabs at the path close together, and each window counts only the children it holds.
    private func removalStakes(atPath path: URL) -> ChildStakes {
        let closing = familyWindows.flatMap { window in
            window.controlCoordinator.tabsClosing(atPath: path).map {
                FamilyStakes.Tab(window: window.windowID, tab: $0)
            }
        }
        return ChildStakes.compute(
            windows: familyWindows, owner: owner, closing: Set(closing), panes: [], sparingWorkOf: nil
        ).held(by: owner)
    }

    // Async: an agent exit arrives inside its surface callback, which closing a pane would re-enter.
    func closeFloatsOutlivingTheirAgents() {
        guard !owner.didTearDown else { return }
        DispatchQueue.main.async { [weak owner] in
            guard let owner, !owner.didTearDown else { return }
            let floats = owner.controlCoordinator.familyWindows.flatMap { window in
                window.controlCoordinator.floatPanes().map {
                    (scope: (window: window, tab: $0.tab), token: $0.pane.token, parent: $0.pane.record.parent)
                }
            }
            for orphan in AgentLineage.floatsOutlivingAgents(
                floats: floats, pane: owner.controlCoordinator.lineagePane(token:))
            {
                orphan.scope.window.removePane(orphan.token, in: orphan.scope.tab, by: .agent)
            }
        }
    }

    func paneReplaced(_ surface: SurfaceID) {
        guard owner.attentionCoordinator.runsAgent(surface) else { return }
        let tab = owner.attentionCoordinator.registeredTab(for: surface)
        owner.attentionCoordinator.release([surface])
        owner.attentionCoordinator.register(surface, tab: tab)
        closeFloatsOutlivingTheirAgents()
    }

    func dockFloat(_ token: Int, in tab: TabID) async -> FloatDock.Refusal? {
        guard let c = owner.controller(tab), let workspace = workspace(of: tab) else { return .closed }
        guard let server = owner.terminalServer else { return .notStarted }
        owner.layOutUnmounted(c)
        let shown = c.paneHandles.first { $0.token == token }?.surfaceID
        let dock = FloatDock(
            workspaceMachine: workspace.machineID.map(MachineNames.name), address: { server.address(of: $0) },
            outliveParent: { try await server.outliveParent($0) },
            endWithParent: { try await server.endWithParent($0) })
        var flight: TabPaneFlight?
        let refusal = await docks.run(token) { [owner] _ in
            await dock.dock(token, in: c) {
                guard !owner.didTearDown, let shown, let overlay = owner.floats.paneOverlay(shown, in: tab) else {
                    return
                }
                flight = TabPaneFlight(in: owner.window, tab: c, moving: token, including: [token: overlay.cardView])
            }
        }
        guard refusal == nil, !owner.didTearDown else { return refusal }
        shown.map { owner.floats.removePanePresentation($0, transferring: true) }
        flight?.play()
        owner.attentionCoordinator.renderAgents()
        owner.onLayoutChanged?()
        return nil
    }

    enum FloatHeaderAction: Equatable { case dock, moveScratchToLayout, close, ignore }

    static func floatHeaderAction(for control: PaneHeader.Control, showsScratch: Bool) -> FloatHeaderAction {
        switch control {
        case .dock: .dock
        case .moveToLayout: showsScratch ? .moveScratchToLayout : .ignore
        default: .close
        }
    }

    func floatHeaderPressed(_ control: PaneHeader.Control) {
        switch Self.floatHeaderAction(for: control, showsScratch: owner.floats.showsScratch) {
        case .dock: dockShownFloat()
        case .moveScratchToLayout: owner.workspacesCoordinator.moveFocusedPane(.movePaneToLayout)
        case .close: requestCloseShownFloat()
        case .ignore: break
        }
    }

    private func requestCloseShownFloat() {
        if let pane = owner.floats.shownPaneSurface { return requestClose(agent: pane, refusing: .closeFloat) }
        confirmEnding(owner.floats.shownSurface) { [weak owner] in owner?.floats.endActive() }
    }

    // A terminal that has not started has no address yet, and docks or is refused once it has one.
    func runsOnWorkspaceMachine(_ surface: TerminalSurface, in tab: TabID) -> Bool {
        guard let at = owner.terminalServer?.address(of: surface) else { return true }
        return TerminalAddress.machine(of: at) == workspace(of: tab)?.machineID.map(MachineNames.name)
    }

    private func agentFloat(_ surface: SurfaceID?) -> (tab: TabID, pane: PaneHandle)? {
        surface.flatMap { surface in pane { $0.location == .float && $0.surfaceID == surface } }
    }

    func canDock(float surface: SurfaceID) -> Bool {
        guard let (tab, pane) = agentFloat(surface), let terminal = pane.surface else { return false }
        return runsOnWorkspaceMachine(terminal, in: tab)
    }

    func dockShownFloat() { dock(float: owner.floats.shownPaneSurface) }

    // A hidden float can sit in another tab, or behind the float on screen. Docking it leaves the keyboard there.
    func dock(float surface: SurfaceID?) {
        guard let (tab, pane) = agentFloat(surface) else {
            return owner.toasts.show(FloatDock.Refusal.notAgentFloat.toast)
        }
        Task { [weak owner] in
            let refusal = await owner?.controlCoordinator.dockFloat(pane.token, in: tab)
            guard let owner, !owner.didTearDown else { return }
            if let refusal { return owner.toasts.show(refusal.toast) }
            guard owner.activeWorkspace.activeID == tab, !owner.floats.isOpen, !owner.forms.hasCard else { return }
            owner.controller(tab)?.focusPane(token: pane.token)
        }
    }

    private func floatPanes() -> [(tab: TabID, pane: PaneHandle)] {
        owner.workspaces.flatMap { workspace in
            workspace.tabIDs.flatMap { id in
                (workspace.controller(id)?.paneHandles ?? []).filter { $0.location == .float }.map { (id, $0) }
            }
        }
    }

    func paneTokensReleased(_ tokens: [Int]) {
        for peer in familyWindows { peer.controlCoordinator.closeChildren(of: tokens, terminals: !appliesElsewhere) }
    }

    static func closingChildTokens(
        of releasedParents: Set<Int>, isLive: (Int) -> Bool, panes: [PaneHandle]
    ) -> [Int] {
        let ended = releasedParents.filter { !isLive($0) }
        return panes.filter { $0.record.parentAddress == nil && $0.closes(with: ended) }.map(\.token)
    }

    static func closingPages(ofEnded parents: Set<String>, pages: [PaneHandle]) -> [Int] {
        pages.filter { $0.record.closes(whenEnded: parents) }.map(\.token)
    }

    // The terminals whose ending closes a page here, by persistent address.
    var pageParents: Set<String> {
        Set(pages().filter { !$0.page.record.outlivesParent }.compactMap(\.page.record.parentAddress))
    }

    // Async: an ending can land mid-rebuild of the canvas its pane left, which may hold the page too.
    func closePages(ofEnded parents: Set<String>) {
        DispatchQueue.main.async { [weak owner] in
            guard let owner, !owner.didTearDown else { return }
            let control = owner.controlCoordinator
            for token in Self.closingPages(ofEnded: parents, pages: control.pages().map(\.page)) {
                control.closeChild(token)
            }
        }
    }

    // Async: a release lands mid-rebuild of the canvas it came from, which may hold a child too.
    // A parent another window built again by then is live under its old token.
    // Only a page opened here by a pane with no server terminal closes by token: a released token can be a detach.
    private func closeChildren(of parents: [Int], terminals: Bool) {
        guard !owner.didTearDown else { return }
        let parents = Set(parents)
        DispatchQueue.main.async { [weak owner] in
            guard let owner, !owner.didTearDown else { return }
            let control = owner.controlCoordinator
            let pages = Self.closingChildTokens(
                of: parents, isLive: NavRegistry.shared.isLive(token:), panes: control.pages().map(\.page))
            let held = terminals ? control.tabs.flatMap { control.panes(in: $0.id, of: $0.tab) } : []
            let panes = Self.closingChildTokens(of: parents, isLive: NavRegistry.shared.isLive(token:), panes: held)
            let floats = terminals ? control.floatPanes().map { ($0.pane.token, $0.pane.record.parent) } : []
            let ended = parents.filter { !NavRegistry.shared.isLive(token: $0) }
            let losingAgents = AgentLineage.floatsLosingAgents(
                floats: floats, closing: ended, pane: control.lineagePane(token:))
            for token in pages + panes + losingAgents { control.closeChild(token) }
        }
    }

    private func closeChild(_ token: Int) {
        guard let tab = pane(token: token)?.tab ?? page(token: token)?.tab else { return }
        removePane(token, in: tab, by: .agent)
    }

    func removePane(_ token: Int, in tab: TabID, by closer: TerminalCloser) {
        guard let c = owner.controller(tab) else { return }
        if owner.floats.scratch(in: tab)?.token == token {
            owner.floats.endScratch(in: tab, by: closer)
            return
        }
        if c.isSinglePane, c.isTreePane(token: token) { return owner.removeTab(tab, by: closer) }
        c.close(pane: token, by: closer)
    }

    func requestClose(
        agent surface: SurfaceID, refusing action: OfflineMachineGate.Action = .closeAgent,
        over picker: PaletteOverlay? = nil
    ) {
        guard let found = pane(where: { $0.surfaceID == surface }) else {
            return requestCloseToolFloat(surface, refusing: action, over: picker)
        }
        guard let c = owner.controller(found.tab) else { return }
        let lastPane = c.isSinglePane && found.pane.location == .tree
        owner.confirmClosing(found.pane, in: found.tab, lastPane: lastPane, refusing: action, over: picker) {
            [weak self] in
            guard let self, let live = self.pane(where: { $0.surfaceID == surface }), live.tab == found.tab
            else { return }
            self.removePane(live.pane.token, in: live.tab, by: .user)
        }
    }

    // A window's tool float belongs to no workspace, so no offline machine refuses its close.
    private func requestCloseToolFloat(
        _ surface: SurfaceID, refusing action: OfflineMachineGate.Action, over picker: PaletteOverlay?
    ) {
        let workspace = owner.floats.float(of: surface)?.tab.flatMap { owner.workspace(of: $0) }
        guard !owner.offline.refuses(workspace, action) else { return }
        let end = owner.offline.rechecking(workspace, action) { [weak owner] in owner?.floats.end(surface) }
        confirmEnding(owner.floats.surface(surface), over: picker, end: end)
    }

    // A tool float is no pane, so it has no children and its own program is all a close can stop.
    func confirmEnding(_ surface: TerminalSurface?, over picker: PaletteOverlay? = nil, end: @escaping () -> Void) {
        guard let surface, surface.isBusy else { return end() }
        let prompt = CloseWarning.prompt(
            closing: .float(running: surface.programInFront))
        if let picker { return picker.presentConfirm(prompt, onConfirm: end) }
        owner.forms.presentConfirm(prompt, onConfirm: end)
    }

    func closeStakes(atPath path: URL) -> CloseStakes {
        let tabs = tabsClosing(atPath: path)
        let children = removalStakes(atPath: path)
        let closesWindow = closedByRemoval(atPath: path).thisWindow || children.closesWindow
        return CloseStakes(
            closesWindow: closesWindow, isRunning: tabs.contains(where: isRunning(tab:)) || children.isRunning,
            panes: tabs.flatMap { tab in
                (owner.controller(tab)?.paneHandles ?? []).filter { $0.surface?.isBusy == true }.map {
                    listing(of: $0, in: tab)
                }
            } + children.listings,
            floats: tabs.flatMap { owner.floats.runningTitles(scope: $0) } + children.floatTitles
                + (closesWindow ? owner.floats.runningTitles(scope: nil) : []))
    }

    func closeWindowPrompt() -> ConfirmPrompt? {
        if let server = owner.serverKeepingWorkOnClose?() {
            let busy = owner.allTerminalSurfaces.filter(\.isBusy)
            return LastWindowNotice.shared.closePrompt(
                stopsOutsideServer: busy.contains { !server.serves($0) },
                keepsPrograms: busy.contains(where: server.serves))
        }
        let children = childStakes(closing: Set(owner.allTabIDs))
        guard windowIsRunning || children.isRunning || children.hasCascaded || !children.otherWindows.isEmpty
        else { return nil }
        return CloseWarning.prompt(
            closing: .window(running: windowIsRunning),
            naming: runningNamesInWindow() + children.names(outside: owner),
            alsoClosing: children.cascadedNames,
            closingOtherWindows: children.otherWindows.count)
    }

    var windowIsRunning: Bool {
        owner.workspaces.contains(where: isRunning(workspace:)) || owner.floats.hasBusy
    }

    func isRunning(tab id: TabID) -> Bool {
        owner.controller(id)?.allSurfaces.contains(where: \.isBusy) == true || owner.floats.hasBusyInScope(id)
    }

    func isRunning(workspace: WorkspaceController) -> Bool {
        workspace.allSurfaces.contains(where: \.isBusy)
            || workspace.tabIDs.contains(where: owner.floats.hasBusyInScope)
    }

    func hiddenRunningNames(inTab id: TabID) -> [String] {
        let drawers = (owner.controller(id)?.hiddenRunningDrawers ?? []).map(CloseWarning.drawerName)
        let floatPanes = (owner.controller(id)?.paneHandles ?? []).filter {
            $0.location == .float && $0.surface?.isBusy == true && $0.surfaceID != owner.floats.shownPaneSurface
        }
        return drawers + floatPanes.map(CloseWarning.paneName) + owner.floats.hiddenRunningTitles(scope: id)
    }

    func runningNamesInWindow() -> [String] {
        let named: [String]
        if owner.workspaces.count > 1 || owner.machines.isOnEmptyMachine {
            named = owner.workspaces.filter(isRunning(workspace:)).map(\.name)
        } else if owner.activeWorkspace.tabIDs.count > 1 {
            named = runningTabNames(among: owner.activeWorkspace.tabIDs)
        } else {
            named = owner.activeWorkspace.activeID.map(hiddenRunningNames(inTab:)) ?? []
        }
        return named + owner.floats.hiddenRunningTitles(scope: nil)
    }

    func runningTabNames(among tabs: [TabID]) -> [String] {
        tabs.filter(isRunning(tab:)).map(owner.title(of:))
    }

    func layout(address: (TerminalSurface) -> String?, where included: (WorkspaceController) -> Bool = { _ in true })
        -> [LayoutDocument.Workspace]
    {
        owner.workspaces.filter { $0.isRecordedInLayout && included($0) }.map { workspace in
            var layout = workspace.layout(address: address)
            for id in workspace.tabIDs {
                guard let index = layout.tabs.firstIndex(where: { $0.key == workspace.controller(id)?.key }) else {
                    continue
                }
                layout.tabs[index].scratch = owner.floats.scratchLayout(in: id, address: address)
            }
            return layout
        }
    }

    // Before `mountAndStart`, so the first workspace it replaces has started nothing.
    func restore(_ restored: [LayoutRestore.RestoredWorkspace], active: Int) {
        owner.window.contentView?.layoutSubtreeIfNeeded()
        let blank = owner.workspaces
        let opened = restored.map { restoreWorkspace($0) }
        guard !opened.isEmpty else { return }
        owner.replaceInitialWorkspaces(blank, active: opened[min(max(active, 0), opened.count - 1)])
    }

    func awaitsReattach(to address: String) -> Bool { reattachments.awaits(address) }

    var holdsRecoveredWorkspace: Bool { owner.workspaces.contains(where: \.isRecovered) }

    var configuredFolders: [(UUID, URL)] {
        owner.workspaces.filter { $0.isOnThisMac && $0.isConfigured }.map { ($0.key, $0.folder) }
    }

    private func tabWorkspace(
        for orphan: LayoutRestore.Orphan, _ placement: OrphanPlacement, taking tab: TabID
    ) -> WorkspaceController? {
        if let found = placement.workspace(for: orphan, among: owner.workspaces, active: owner.activeWorkspace) {
            found.append(tab)
            return found
        }
        let open = Set(owner.workspaces.map(\.key))
        guard let made = placement.madeWorkspace(for: orphan, inWindowHolding: open) else { return nil }
        let workspace = WorkspaceController(
            id: owner.mintWorkspaceID(), isConfigured: false, name: made.name, folder: made.folder, firstTab: tab,
            machineID: orphan.machineID, key: made.key)
        owner.appendWorkspace(workspace)
        return workspace
    }

    func adopt(_ orphan: LayoutRestore.Orphan, into placement: OrphanPlacement) -> Bool {
        let tabs = owner.workspaces.filter { placement.admits($0, for: orphan) }.flatMap(\.controllers)
        switch placement {
        case .besidePane:
            let addressOf = { [terminalServer = owner.terminalServer] in terminalServer?.address(of: $0) }
            guard case .beside(_, let direction)? = orphan.placement,
                let (c, pane) = orphan.splitTarget(among: tabs, addressOf: addressOf)
            else { return false }
            let terminal = reattachments.adopting(orphan.terminal)
            let cwd = terminal.cwd.map { URL(fileURLWithPath: $0) }
            guard
                case .opened = c.split(
                    pane: pane.token, axis: direction.axis, command: nil, cwd: cwd, restoring: terminal.pane)
            else {
                reattachments.forget(terminal)
                return false
            }
        case .itsTab:
            guard let key = orphan.tab, let c = tabs.first(where: { $0.key == key }) else { return false }
            let terminal = reattachments.adopting(orphan.terminal)
            _ = c.openFloatPane(
                running: nil, cwd: terminal.cwd.map { URL(fileURLWithPath: $0) }, in: owner.floatPaneSize,
                restoring: terminal.pane, terminal: terminal.terminal)
        case .itsWorkspace, .activeWorkspace, .recoveredWorkspace, .newWorkspaceWhereAsked, .newWorkspace:
            let id = owner.mintTabID()
            guard let workspace = tabWorkspace(for: orphan, placement, taking: id) else { return false }
            let terminal = reattachments.adopting(orphan.terminal)
            let keys = Set(familyWindows.flatMap(\.allTabControllers).map(\.key))
            let c = owner.makeController(
                cwd: terminal.cwd.map { URL(fileURLWithPath: $0) }, key: OrphanPlacement.tabKey(for: orphan, in: keys),
                in: workspace, restoring: .leaf(terminal), mainPane: nil)
            workspace.setController(c, for: id)
            owner.wire(c, id: id)
            c.start()
            owner.layOutUnmounted(c)
            owner.renderTabBar()
        }
        owner.onLayoutChanged?()
        return true
    }

    // A tab in `moved`, by tab key, comes from the workspace holding it, still running.
    // Another app's workspace adopts its terminals, so one gone meanwhile closes its pane instead of starting a shell.
    func restoreWorkspace(
        _ restored: LayoutRestore.RestoredWorkspace, receiving moved: [UUID: TabID] = [:],
        transit: LayoutTransit = LayoutTransit(), adopts: Bool = false
    ) -> WorkspaceController {
        let layout = restored.layout
        let tabs = layout.tabs.map { moved[$0.key] ?? owner.mintTabID() }
        let workspace = WorkspaceController(
            id: owner.mintWorkspaceID(), isConfigured: restored.isConfigured, name: layout.name,
            folder: restored.folder,
            firstTab: tabs[0], origin: restored.origin, machineID: restored.machineID,
            key: layout.key, recipeWait: restored.recipeWait)
        workspace.pinnedName = layout.pinnedName
        owner.appendWorkspace(workspace)
        for (index, id) in tabs.enumerated() {
            if index > 0 { workspace.append(id) }
            let tab = layout.tabs[index]
            if moved[tab.key] != nil, let source = owner.workspaces.first(where: { $0.controller(id) != nil }) {
                owner.workspacesCoordinator.hand(id, from: source, to: workspace) {
                    workspace.setController($0, for: id)
                }
                continue
            }
            restoreTab(
                tab, as: id, in: workspace, config: restored.config, recipeTab: restored.recipeTab(of: tab),
                focusedPane: restored.focusedPane(of: tab), view: restored.view(of: tab), transit: transit,
                adopts: adopts)
        }
        workspace.select(tabs[restored.activeTab])
        return workspace
    }

    // A pane `transit` holds arrives still running.
    func restoreTab(
        _ layout: LayoutDocument.Tab, as id: TabID, in workspace: WorkspaceController, config: Workspace?,
        recipeTab: Int?, focusedPane: Int = 0, view: LayoutViewMemory.Tab? = nil, transit: LayoutTransit,
        adopts: Bool = false
    ) {
        let tab = layout.mapTerminals {
            adopts && !transit.holds($0) ? adopting($0, from: transit) : reattaching($0, from: transit)
        }
        let c = owner.makeController(
            cwd: workspace.folder, key: tab.key, in: workspace, config: config, tab: tab.recipe?.tab,
            restoring: tab.panes, focusedPane: focusedPane, mainPane: tab.recipe?.mainPane,
            transit: transit)
        c.recipeTab = recipeTab
        c.pinnedTitle = tab.name
        workspace.setController(c, for: id)
        owner.wire(c, id: id)
        c.start()
        c.restoreDrawers(tab.drawers, view: view, transit: transit)
        c.restoreFloats(tab.floats, in: owner.floatPaneSize, transit: transit)
        tab.scratch.map { TabPlace.restoreScratch($0, in: id, of: owner, transit: transit) }
        for terminal in tab.panes.terminals {
            guard let token = terminal.pane, let record = terminal.record else { continue }
            c.updateRecord(pane: token) { record.apply(to: &$0) }
        }
        owner.layOutUnmounted(c)
    }

    func reattaching(_ terminal: LayoutDocument.Terminal, from transit: LayoutTransit) -> LayoutDocument.Terminal {
        transit.holds(terminal) ? terminal : reattachments.reattaching(transit.namingToken(of: terminal))
    }

    func adopting(_ terminal: LayoutDocument.Terminal, from transit: LayoutTransit) -> LayoutDocument.Terminal {
        reattachments.adopting(transit.namingToken(of: terminal))
    }

    func layoutView(address: (TerminalSurface) -> String?) -> LayoutViewMemory.Window {
        let saved = owner.machines.savedView
        return LayoutViewMemory.Window(
            frame: owner.layoutFrame, sidebarDocked: owner.sidebar.isDocked,
            machineScope: saved.scope, activeWorkspace: saved.workspace,
            workspaces: owner.workspaces.filter(\.isRecordedInLayout).map { workspace in
                LayoutViewMemory.Workspace(
                    key: workspace.key, activeTab: workspace.activeID.flatMap { workspace.controller($0)?.key },
                    tabs: workspace.tabIDs.compactMap { workspace.controller($0)?.layoutView(address: address) })
            })
    }
}
