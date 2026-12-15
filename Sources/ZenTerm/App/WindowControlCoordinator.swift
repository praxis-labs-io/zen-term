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

    // Another writer's document says which panes leave, so a parent it removes never closes the children it keeps.
    private var appliesElsewhere = false

    init(owner: WindowController, reattachments: PaneReattachments) {
        self.owner = owner
        self.reattachments = reattachments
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
                panes: (tab.paneHandles + tab.pageHandles).map { listing(of: $0, tabNamed: tab.pinnedTitle != nil) }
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

    // A web pane has no folder, program or agent, and its tab's name says nothing about it.
    private func listing(of pane: PaneHandle, tabNamed: Bool) -> ListResult.Pane {
        let parent = pane.record.parent.flatMap { NavRegistry.shared.isLive(token: $0) ? $0 : nil }
        let parentAddress = parent.flatMap(familyPane(token:))?.pane.surface.flatMap {
            owner.terminalServer?.address(of: $0)
        }
        let float: Bool? = pane.location == .float ? true : nil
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
                token: pane.token, drawer: nil, float: float, title: page.title, cwd: nil, busy: false, agent: nil,
                name: pane.record.name, parent: parent, parentAddress: parentAddress, kind: "web",
                url: page.url?.absoluteString)
        }
    }

    func pane(token: Int) -> (tab: TabID, pane: PaneHandle)? { pane { $0.token == token } }

    private var tabs: [(id: TabID, tab: TabController)] {
        owner.workspaces.flatMap { workspace in
            workspace.tabIDs.compactMap { id in workspace.controller(id).map { (id, $0) } }
        }
    }

    func pane(where matches: (PaneHandle) -> Bool) -> (tab: TabID, pane: PaneHandle)? {
        for tab in tabs { if let pane = tab.tab.paneHandles.first(where: matches) { return (tab.id, pane) } }
        return nil
    }

    func panes(childOf parent: Int) -> [(tab: TabID, pane: PaneHandle)] {
        tabs.flatMap { tab in tab.tab.paneHandles.filter { $0.record.parent == parent }.map { (tab.id, $0) } }
    }

    func panes(named name: String) -> [(tab: TabID, pane: PaneHandle)] {
        tabs.flatMap { tab in tab.tab.paneHandles.filter { $0.record.name == name }.map { (tab.id, $0) } }
    }

    func updateRecord(pane token: Int, _ change: (inout PaneRecord) -> Void) {
        guard let (tab, _) = pane(token: token) else { return }
        owner.controller(tab)?.updateRecord(pane: token, change)
        owner.attentionCoordinator.renderAgents()
    }

    func listing(of id: WorkspaceID) -> ViewResult.Workspace? {
        workspace(id: id).map(listing(of:))
    }

    func hasAgent(atOrAbove token: Int) -> Bool {
        var seen: Set<Int> = []
        var next: Int? = token
        while let current = next, seen.insert(current).inserted, let found = familyPane(token: current) {
            if found.window.runsAgent(found.pane) { return true }
            next = found.pane.record.parent
        }
        return false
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
        tabs.flatMap { tab in tab.tab.pageHandles.map { (tab.id, $0) } }
    }

    func focusedPane(of tab: TabID) -> PaneHandle? {
        guard let c = owner.controller(tab) else { return nil }
        let focused = owner.floats.shownPaneSurface.flatMap { c.isFloatPane($0) ? $0 : nil } ?? c.focusedSurfaceID
        return c.paneHandles.first { $0.surfaceID == focused }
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

    func closeStakes(tab id: TabID, sparingWorkOf spared: Int? = nil) -> CloseStakes? {
        guard let workspace = workspace(of: id), let tab = owner.controller(id) else { return nil }
        let children = childStakes(closing: [id], sparingWorkOf: spared)
        let closesWindow = workspace.tabIDs.count == 1 && owner.holdsOneWorkspace || children.closesWindow
        let busy = tab.paneHandles.filter { $0.surface?.isBusy == true && $0.token != spared }
        let running = spared == nil ? isRunning(tab: id) : !busy.isEmpty || owner.floats.hasBusyInScope(id)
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

    func childStakes(closing tabs: Set<TabID>, panes: Set<Int> = [], sparingWorkOf spared: Int? = nil)
        -> ChildStakes
    {
        let closing = Set(tabs.map { ChildStakes.Tab(window: ObjectIdentifier(owner), tab: $0) })
        return familyStakes(closing: closing, panes: panes, sparingWorkOf: spared)
    }

    // Every window's tabs at the path close together, and each window counts only the children it holds.
    private func removalStakes(atPath path: URL) -> ChildStakes {
        let closing = familyWindows.flatMap { window in
            window.controlCoordinator.tabsClosing(atPath: path).map {
                ChildStakes.Tab(window: ObjectIdentifier(window), tab: $0)
            }
        }
        return familyStakes(closing: Set(closing), panes: [], sparingWorkOf: nil).held(by: owner)
    }

    // Children close after their parent, wherever they are in any window, so the warning has to count them first.
    // A child that is its tab's last pane takes the tab, with its drawers and floats, so those count too.
    private func familyStakes(closing tabs: Set<ChildStakes.Tab>, panes: Set<Int>, sparingWorkOf spared: Int?)
        -> ChildStakes
    {
        let windows = familyWindows
        let every = windows.flatMap { window in
            window.workspaces.flatMap { workspace in
                workspace.tabIDs.flatMap { id in
                    (workspace.controller(id)?.paneHandles ?? []).map {
                        ChildStakes.Pane(window: window, tab: id, pane: $0)
                    }
                }
            }
        }
        let pages = windows.flatMap { window in
            window.pages().map { (key: ChildStakes.Tab(window: ObjectIdentifier(window), tab: $0.tab), page: $0.page) }
        }
        var closing = panes.union(every.filter { tabs.contains($0.key) }.map(\.pane.token))
        var children: [ChildStakes.Pane] = []
        var lineage: Set<Int> = spared.map { [$0] } ?? []
        var cascadedTabs: [ChildStakes.Tab] = []
        let tabCloses = { (key: ChildStakes.Tab) in
            tabs.contains(key)
                || (every.filter { $0.key == key && $0.pane.location == .tree }.map(\.pane.token)
                    + pages.filter { $0.key == key && $0.page.location != .float }.map(\.page.token)).allSatisfy {
                        closing.contains($0)
                    }
        }
        var grew = true
        while grew {
            grew = false
            for entry in every where !closing.contains(entry.pane.token) && entry.pane.closes(with: closing) {
                closing.insert(entry.pane.token)
                children.append(entry)
                if entry.pane.closes(with: lineage) { lineage.insert(entry.pane.token) }
                grew = true
            }
            for entry in pages where !closing.contains(entry.page.token) && entry.page.record.closes(with: closing) {
                closing.insert(entry.page.token)
                grew = true
            }
            for key in Set(every.map(\.key) + pages.map(\.key))
            where !tabs.contains(key) && !cascadedTabs.contains(key) && tabCloses(key) {
                cascadedTabs.append(key)
                for owned in every where owned.key == key && owned.pane.location != .tree {
                    closing.insert(owned.pane.token)
                    children.append(owned)
                }
                grew = true
            }
        }
        guard !children.isEmpty || !cascadedTabs.isEmpty else {
            return ChildStakes(running: [], floats: [], closesWindow: false, otherWindows: [])
        }
        let empties = { (window: WindowController) in
            !window.workspaces.isEmpty
                && window.workspaces.allSatisfy {
                    $0.tabIDs.allSatisfy { tabCloses(ChildStakes.Tab(window: ObjectIdentifier(window), tab: $0)) }
                }
        }
        let otherWindows = windows.filter { $0 !== owner && empties($0) }
        let floats =
            cascadedTabs.flatMap { key in
                windows.first { ObjectIdentifier($0) == key.window }.map { window in
                    window.floats.runningTitles(scope: key.tab).map { (window: window, title: $0) }
                } ?? []
            }
            + otherWindows.flatMap { window in
                window.floats.runningTitles(scope: nil).map { (window: window, title: $0) }
            }
        return ChildStakes(
            running: children.filter {
                $0.pane.surface?.isBusy == true && (spared == nil || !lineage.contains($0.pane.token))
            },
            floats: floats, closesWindow: empties(owner), otherWindows: otherWindows)
    }

    // Async: an agent exit arrives inside its surface callback, which closing a pane would re-enter.
    func closeFloatsOutlivingTheirAgents() {
        guard !owner.didTearDown else { return }
        DispatchQueue.main.async { [weak owner] in
            guard let owner, !owner.didTearDown else { return }
            for window in owner.controlCoordinator.familyWindows {
                for (tab, pane) in window.controlCoordinator.floatPanes()
                where pane.record.parent.map({ !window.hasAgent(atOrAbove: $0) }) ?? false {
                    window.removePane(pane.token, in: tab, by: .agent)
                }
            }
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

    // Async: a release lands mid-rebuild of the canvas it came from, which may hold a child too.
    // A web pane lives only in this app, so the app closes it with its parent even where the server closes terminals.
    private func closeChildren(of parents: [Int], terminals: Bool) {
        guard !owner.didTearDown else { return }
        let parents = Set(parents)
        DispatchQueue.main.async { [weak owner] in
            guard let owner, !owner.didTearDown else { return }
            let control = owner.controlCoordinator
            let pages = control.pages().map(\.page).filter { $0.record.closes(with: parents) }.map(\.token)
            let panes = terminals ? control.tabs.flatMap(\.tab.paneHandles).filter { $0.closes(with: parents) } : []
            for token in pages + panes.map(\.token) {
                guard let tab = control.pane(token: token)?.tab ?? control.page(token: token)?.tab else { continue }
                control.removePane(token, in: tab, by: .agent)
            }
        }
    }

    func removePane(_ token: Int, in tab: TabID, by closer: TerminalCloser) {
        guard let c = owner.controller(tab) else { return }
        if c.isSinglePane, !c.isFloatPane(token: token) { return owner.removeTab(tab, by: closer) }
        c.close(pane: token, by: closer)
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
        guard windowIsRunning || children.isRunning || !children.otherWindows.isEmpty else { return nil }
        return CloseWarning.prompt(
            closing: .window, naming: runningNamesInWindow() + children.names(outside: owner),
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
        if owner.workspaces.count > 1 {
            named = owner.workspaces.filter(isRunning(workspace:)).map(\.name)
        } else if owner.activeWorkspace.tabIDs.count > 1 {
            named = runningTabNames(in: owner.activeWorkspace)
        } else {
            named = owner.activeWorkspace.activeID.map(hiddenRunningNames(inTab:)) ?? []
        }
        return named + owner.floats.hiddenRunningTitles(scope: nil)
    }

    func runningTabNames(in workspace: WorkspaceController) -> [String] {
        workspace.tabIDs.filter(isRunning(tab:)).map(owner.title(of:))
    }

    func layout(address: (TerminalSurface) -> String?, where included: (WorkspaceController) -> Bool = { _ in true })
        -> [LayoutDocument.Workspace]
    {
        owner.workspaces.filter { $0.isRecordedInLayout && included($0) }.map { $0.layout(address: address) }
    }

    // Before `mountAndStart`, so the first workspace it replaces has started nothing.
    func restore(_ restored: [LayoutRestore.RestoredWorkspace], active: Int) {
        owner.window.contentView?.layoutSubtreeIfNeeded()
        let blank = owner.workspaces
        let opened = restored.map(restoreWorkspace)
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
        guard let made = placement.madeWorkspace(for: orphan) else { return nil }
        let workspace = WorkspaceController(
            id: owner.mintWorkspaceID(), isConfigured: false, name: made.name, folder: made.folder, firstTab: tab,
            machineID: orphan.machineID, key: made.key)
        owner.appendWorkspace(workspace)
        return workspace
    }

    func adoptScratch(_ address: String, forTab key: UUID) -> Bool {
        guard let id = owner.allTabIDs.first(where: { owner.controller($0)?.key == key }),
            let workspace = owner.workspace(of: id)
        else { return false }
        return owner.floats.adoptScratch(
            in: id, cwd: owner.controller(id)?.sessionCWD, on: owner.controller(id)?.machine() ?? .thisMac,
            backingScale: owner.window.backingScaleFactor,
            start: owner.paneLauncher.start(
                labels: ServerLabel.forTool(tab: key, workspace: workspace.key), reattaching: address))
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
        case .itsWorkspace, .activeWorkspace, .recoveredWorkspace, .newWorkspace:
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

    private func restoreWorkspace(_ restored: LayoutRestore.RestoredWorkspace) -> WorkspaceController {
        let layout = restored.layout
        let tabs = layout.tabs.map { _ in owner.mintTabID() }
        let workspace = WorkspaceController(
            id: owner.mintWorkspaceID(), isConfigured: restored.isConfigured, name: layout.name,
            folder: restored.folder,
            firstTab: tabs[0], origin: restored.origin, machineID: restored.machineID,
            seat: owner.workspacesCoordinator.groupSeat(
                config: restored.config, origin: restored.origin, folder: restored.folder, on: restored.machineID),
            key: layout.key, recipeWait: restored.recipeWait)
        workspace.pinnedName = layout.pinnedName
        owner.appendWorkspace(workspace)
        for (index, id) in tabs.enumerated() {
            if index > 0 { workspace.append(id) }
            let tab = layout.tabs[index]
            restoreTab(
                tab, as: id, in: workspace, config: restored.config, recipeTab: restored.recipeTab(of: tab),
                focusedPane: restored.focusedPane(of: tab), view: restored.view(of: tab))
        }
        workspace.select(tabs[restored.activeTab])
        return workspace
    }

    private func restoreTab(
        _ layout: LayoutDocument.Tab, as id: TabID, in workspace: WorkspaceController, config: Workspace?,
        recipeTab: Int?, focusedPane: Int = 0, view: LayoutViewMemory.Tab? = nil
    ) {
        let tab = layout.mapTerminals(reattachments.reattaching)
        let c = owner.makeController(
            cwd: workspace.folder, key: tab.key, in: workspace, config: config, tab: tab.recipe?.tab,
            restoring: tab.panes, focusedPane: focusedPane, mainPane: tab.recipe?.mainPane)
        c.recipeTab = recipeTab
        c.pinnedTitle = tab.name
        workspace.setController(c, for: id)
        owner.wire(c, id: id)
        c.start()
        c.restoreDrawers(tab.drawers, view: view)
        c.restoreFloats(tab.floats, in: owner.floatPaneSize)
        for terminal in tab.panes.terminals {
            guard let token = terminal.pane, let record = terminal.record else { continue }
            c.updateRecord(pane: token) { record.apply(to: &$0) }
        }
        owner.layOutUnmounted(c)
    }

    // Another writer's workspaces on `machine`. What it closed closes as a local close does, and what it added opens restored.
    func apply(
        _ layouts: [LayoutDocument.Workspace], on machine: String?, opening: [LayoutRestore.RestoredWorkspace] = [],
        gaining: [UUID: LayoutRestore.RestoredWorkspace] = [:], address: (TerminalSurface) -> String?,
        detach: ([TerminalSurface]) -> Void
    ) {
        appliesElsewhere = true
        defer { appliesElsewhere = false }
        let opened = Set(opening.map { restoreWorkspace($0).key })
        let byKey = Dictionary(layouts.map { ($0.key, $0) }) { first, _ in first }
        for workspace in owner.workspaces
        where workspace.machineID == machine && workspace.isRecordedInLayout && !opened.contains(workspace.key) {
            guard let layout = byKey[workspace.key] else {
                detach(workspace.allSurfaces + workspace.tabIDs.flatMap(owner.floats.surfaces(in:)))
                owner.removeWorkspace(workspace.id, by: .agent)
                continue
            }
            workspace.pinnedName = layout.pinnedName
            apply(layout.tabs, to: workspace, as: gaining[workspace.key], address: address, detach: detach)
        }
        owner.refreshWorkspaceNames()
        owner.renderTabBar()
    }

    // New tabs open first, so a workspace whose every tab another writer replaced never closes on the way.
    private func apply(
        _ tabs: [LayoutDocument.Tab], to workspace: WorkspaceController, as restored: LayoutRestore.RestoredWorkspace?,
        address: (TerminalSurface) -> String?, detach: ([TerminalSurface]) -> Void
    ) {
        let shown = workspace.tabIDs.compactMap { id in workspace.controller(id).map { (id, $0) } }
        let shownKeys = Set(shown.map(\.1.key))
        for tab in tabs where !shownKeys.contains(tab.key) {
            let id = owner.mintTabID()
            workspace.append(id)
            let resolved = restored?.layout.tabs.first { $0.key == tab.key } ?? tab
            let recipe = MachineRecipes.recipe(of: tab, in: workspace, restored: restored)
            restoreTab(resolved, as: id, in: workspace, config: recipe.config, recipeTab: recipe.tab)
        }
        let byKey = Dictionary(tabs.map { ($0.key, $0) }) { first, _ in first }
        var order = tabs.map(\.key)
        for (index, (_, c)) in shown.enumerated() where byKey[c.key] == nil {
            order.insert(c.key, at: min(index, order.count))
        }
        workspace.arrange(order)
        for (id, c) in shown {
            guard let tab = byKey[c.key] else {
                detach(c.allSurfaces + owner.floats.surfaces(in: id))
                owner.removeTab(id, by: .agent)
                continue
            }
            c.apply(
                tab, floatArea: owner.floatPaneSize, address: address, detach: detach,
                reattaching: reattachments.reattaching, adopting: reattachments.adopting)
        }
        workspace.arrange(tabs.map(\.key))
    }

    func layoutView(address: (TerminalSurface) -> String?) -> LayoutViewMemory.Window {
        LayoutViewMemory.Window(
            frame: owner.layoutFrame, sidebarDocked: owner.sidebar.isDocked, activeWorkspace: owner.activeWorkspace.key,
            workspaces: owner.workspaces.filter(\.isRecordedInLayout).map { workspace in
                LayoutViewMemory.Workspace(
                    key: workspace.key, activeTab: workspace.activeID.flatMap { workspace.controller($0)?.key },
                    tabs: workspace.tabIDs.compactMap { workspace.controller($0)?.layoutView(address: address) })
            })
    }
}
