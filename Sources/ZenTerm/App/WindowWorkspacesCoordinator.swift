import AppKit
import AppLog
import Foundation
import PaneKit
import ServerKit
import TabKit
import TerminalKit
import WorktreeKit

@MainActor
final class WindowWorkspacesCoordinator {
    unowned let owner: WindowController

    init(owner: WindowController) {
        self.owner = owner
    }

    func foldedMachines(in order: WorkspaceOrder) -> Set<String?> {
        order.foldedMachines(machines: owner.listMachines?() ?? [], folds: owner.sidebar.folds)
    }

    func navigableWorkspaces() -> [WorkspaceID] {
        let current = owner.order
        return current.navigableWorkspaces(skipping: foldedMachines(in: current))
    }

    func position(of id: WorkspaceID) -> Int? {
        let current = owner.order
        return current.position(of: id, skipping: foldedMachines(in: current))
    }

    func cycleWorkspace(_ delta: Int) {
        let current = owner.order
        guard let next = current.stop(after: owner.activeWorkspace.id, delta, skipping: foldedMachines(in: current))
        else { return }
        owner.activate(next)
    }

    func selectWorkspace(_ n: Int) {
        let stops = navigableWorkspaces()
        if stops.indices.contains(n - 1) { owner.activate(stops[n - 1]) }
    }

    func landing(afterClosing id: WorkspaceID, in order: WorkspaceOrder) -> WorkspaceID? {
        order.landing(afterClosing: id, skipping: foldedMachines(in: order))
    }

    func foldsChanged() {
        owner.attentionCoordinator.refreshCards()
        refreshPalette()
    }

    func refreshPalette() {
        (owner.modal?.overlay as? CommandPaletteOverlay)?.refreshCommands()
    }

    func openConfiguredWorkspace(_ ws: Workspace, origin: WorktreeOrigin? = nil) -> WorkspaceID {
        appendWorkspace(named: ws.title, at: ws.path, config: ws, origin: origin).id
    }

    func openUnconfiguredWorkspace(at folder: URL, named name: String? = nil) -> WorkspaceID {
        appendWorkspace(named: name, at: folder, config: nil).id
    }

    func openWorkspace(_ ws: Workspace, origin: WorktreeOrigin? = nil) {
        owner.closeModal()
        if let open = owner.controlCoordinator.configuredWorkspace(at: ws.path) {
            owner.activate(open.id)
            return
        }
        if owner.revealWorkspaceInAnotherWindow?(ws.path) == true { return }
        owner.activate(openConfiguredWorkspace(ws, origin: origin), transition: .instant)
    }

    // The home folder, not the focused pane's: a workspace is a place, and folder identity makes two on one folder collide.
    func newWorkspace(named name: String? = nil) {
        openWorkspace(on: owner.activeWorkspace.machineID, named: name, config: nil)
    }

    // This Mac's sidebar add button, which a form or confirmation in progress keeps out.
    func openWorkspaceOnThisMac() {
        guard !owner.forms.isConfirmOpen, owner.modal?.kind.isForm != true else { return }
        openWorkspace(on: nil, config: nil)
    }

    // A machine is asked for its home when its server has none; a switch or modal made while it answers keeps the screen.
    // `filling` adds to the workspace before it shows.
    func openWorkspace(
        on id: String?, named name: String? = nil, config: Workspace?,
        filling: ((WorkspaceController) -> Void)? = nil
    ) {
        owner.closeModal()
        if let refusal = refusal(on: id) { return owner.showToast(refusal) }
        let askedFrom = (owner.activeWorkspace.id, owner.activeWorkspace.activeID)
        MachineWorkspaces.folder(of: config, on: id, among: owner.listMachines?() ?? []) { [weak self] folder in
            guard let self else { return }
            if let refusal = refusal(on: id) { return owner.showToast(refusal) }
            let opened = appendWorkspace(named: name ?? config?.title, at: folder, config: config, on: id)
            filling?(opened)
            let moved = (owner.activeWorkspace.id, owner.activeWorkspace.activeID) != askedFrom
            let covered = owner.modal != nil || owner.forms.pendingModal.kind != nil || owner.forms.isConfirmOpen
            guard !moved, !covered else { return }
            owner.activate(opened.id, transition: .instant)
        }
    }

    private func refusal(on id: String?) -> ToastContent? {
        MachineWorkspaces.refusal(
            on: id, among: owner.listMachines?() ?? [], newerLayout: owner.newerLayoutMachines?() ?? [])
    }

    func ghostParent(at path: String) -> Workspace? {
        owner.workspaces.lazy.filter(\.isOnThisMac).compactMap(\.origin?.parent).first {
            $0.path.standardizedFileURL.path == path
        }
    }

    func moveActiveWorkspace(_ step: Int) {
        let workspace = owner.activeWorkspace
        guard !owner.offline.refuses(workspace, .move) else { return }
        moveWorkspace(.workspace(workspace.id), by: step)
    }

    // False when it is already at that end of its machine's section.
    @discardableResult
    func moveWorkspace(_ row: SidebarRowID, by step: Int) -> Bool {
        guard let moved = WorkspaceOrder.moving(row, by: step, in: owner.workspaces) else { return false }
        Log.info("workspace moved", category: .workspace)
        arrange(moved)
        return true
    }

    // False when it is already at that end of its tab bar.
    @discardableResult
    func stepTab(_ id: TabID, by step: Int) -> Bool {
        guard owner.workspace(of: id)?.move(id, by: step) == true else { return false }
        Log.info("tab moved", category: .tabs)
        owner.renderTabBar()
        owner.onLayoutChanged?()
        return true
    }

    // The tab leaves as a closed one and arrives as an ordinary one, with no recipe and no environment of its own.
    // `following` shows the moved tab. Otherwise the person stays where they are, on the source's next tab when the
    // moved one was showing. The two workspaces are on one machine.
    func moveTab(_ id: TabID, to destination: WorkspaceID, following: Bool) {
        guard let source = owner.workspace(of: id), let target = owner.workspace(id: destination), source !== target
        else { return }
        let wasShowing = source === owner.activeWorkspace && source.activeID == id
        if wasShowing, !following { dismissOverShowingTab() }
        guard hand(id, from: source, to: target, placing: { target.receive($0, as: id) }) else { return }
        if following { owner.reveal(id) }
        if source.tabIDs.isEmpty {
            owner.closeWorkspace(source, by: .agent)
        } else if wasShowing, !following {
            showActiveTab()
        }
        owner.refreshWorkspaceNames()
        owner.renderTabBar()
        owner.attentionCoordinator.renderAttention()
        refreshPalette()
        owner.onLayoutChanged?()
    }

    // The tab keeps running. The caller shows another tab where this one was showing, and closes a source it emptied.
    @discardableResult
    func hand(
        _ id: TabID, from source: WorkspaceController, to target: WorkspaceController,
        placing place: (TabController) -> Void
    ) -> Bool {
        guard let controller = source.release(id) else { return false }
        Log.info("tab moved to another workspace", category: .tabs)
        controller.takeRecipe(nil, at: nil)
        controller.workspaceEnv = [:]
        place(controller)
        relabel(controller, tab: id, into: target)
        return true
    }

    func dismissOverShowingTab() {
        if owner.floats.isOpen { owner.floats.close() }
        owner.forms.cancelConfirm(navigating: true)
    }

    func showActiveTab() {
        if let active = owner.activeWorkspace.activeID { owner.attentionCoordinator.visit(active) }
        owner.mount(.instant)
    }

    // zen and a relaunch read a terminal's workspace from its labels, and `zen workspace close` ends by them.
    private func relabel(_ controller: TabController, tab id: TabID, into workspace: WorkspaceController) {
        let labels = ServerLabel.forPane(tab: controller.key, workspace: workspace.key)
        for surface in controller.allSurfaces + owner.floats.surfaces(in: id) {
            owner.terminalServer?.label(surface, labels)
        }
    }

    // Read at each start, since a tab moves between workspaces.
    func surfaceStart(tab key: UUID, madeIn made: WorkspaceController) -> SurfaceStart {
        let launcher = owner.paneLauncher
        // `made` first, since a merge can leave one tab key in two workspaces.
        let holder = { [weak owner, weak made] () -> WorkspaceController? in
            let holds = { (workspace: WorkspaceController) in workspace.controllers.contains { $0.key == key } }
            if let made, holds(made) { return made }
            return owner?.workspaces.first(where: holds) ?? made
        }
        // Looked up again when it runs, since the tab can move while its pane attaches.
        var rerun: (@MainActor (Int) async -> TerminalSurfaceConfig?)?
        if made.machineID != nil {
            rerun = { pane in
                guard let workspace = holder(), let current = MachineRecipes.rerun(tab: key, of: workspace) else {
                    return nil
                }
                return await current(pane)
            }
        }
        return { [rerun] surface, id, launch, own in
            launcher.start(labels: ServerLabel.forPane(tab: key, workspace: holder()?.key), rerun: rerun)(
                surface, id, launch, own)
        }
    }

    // A list already in this order changes nothing.
    func arrange(_ arranged: [WorkspaceController]) {
        guard arranged.map(\.id) != owner.workspaces.map(\.id) else { return }
        owner.arrangeWorkspaces(arranged)
        owner.renderTabBar()
        refreshPalette()
        owner.forms.refreshOpenPicker()
        owner.onOpenWorkspacesChanged?()
    }

    private func appendWorkspace(
        named name: String?, at folder: URL, config: Workspace?, origin: WorktreeOrigin? = nil,
        on machineID: String? = nil
    ) -> WorkspaceController {
        Log.info("workspace opened", category: .workspace)
        let tabs = (0..<(config?.tabs.count ?? 1)).map { _ in owner.mintTabID() }
        let workspace = WorkspaceController(
            id: owner.mintWorkspaceID(), isConfigured: config != nil, name: name, folder: folder, firstTab: tabs[0],
            origin: origin, machineID: machineID, machineConfig: machineID.flatMap { _ in config })
        owner.appendWorkspace(workspace)
        for (index, tab) in tabs.enumerated() {
            if index > 0 { workspace.append(tab) }
            owner.installController(id: tab, in: workspace, cwd: folder, config: config, tab: index)
        }
        if let config { workspace.select(tabs[config.focus.tab]) }
        owner.renderTabBar()
        return workspace
    }

    func rearrangeFocusedRun(_ change: PaneRearrangement) {
        let workspace = owner.activeWorkspace
        if !owner.offline.refuses(workspace, .move) { workspace.activeController?.rearrange(change) }
    }

    // While Scratch shows, its pane is the focused one.
    func moveFocusedPane(_ command: ReservedChord) {
        let workspace = owner.activeWorkspace
        guard !owner.offline.refuses(workspace, .move), let id = workspace.activeID,
            let tab = workspace.activeController
        else { return }
        let inScratch = owner.floats.showsScratch(in: id) ? owner.floats.scratch(in: id)?.token : nil
        guard let pane = inScratch ?? tab.focusedPaneToken else { return }
        switch command {
        case .movePaneToDrawer(let edge): movePaneByHand(pane, to: .drawer(edge, of: nil))
        case .movePaneToScratch: movePaneByHand(pane, to: .scratch(of: nil))
        case .movePaneToLayout: movePaneByHand(pane, to: .tab(id))
        case .movePaneToFloat: movePaneByHand(pane, to: .float)
        default: movePaneByHand(pane, to: .newTab(in: nil))
        }
    }

    // Nil unless the pane is its tab's only tiled one. The move and the picker's New Tab row both ask here.
    func lastPaneMove(
        _ token: Int, leaving tab: TabID, toNewTabBeside: Bool, stayingInTab: Bool = false
    ) -> LastPaneMove? {
        guard let source = owner.controller(tab), source.isSinglePane, source.isTreePane(token: token) else {
            return nil
        }
        let gone = Set([token] + source.floats(following: token))
        return .outcome(
            toNewTabBeside: toNewTabBeside, staysInTab: stayingInTab,
            stakes: owner.controlCoordinator.closeStakes(tab: tab, leaving: gone))
    }

    // What a pane's header asks of its window: a command, or a drop on a slot or a drawer of the tab.
    func connectHeaders(of tab: TabController, id: TabID) {
        tab.movesToFloat = { [weak self] token in
            guard let self, case .success = floatMove.target(of: token) else { return false }
            return true
        }
        tab.onHeaderControl = { [weak self, weak tab] chord in
            guard let self, tab === owner.activeController else { return }
            owner.handle(chord)
        }
        tab.onPaneDrop = { [weak self, weak tab] token, slot in
            guard let self, let tab else { return }
            let offline = owner.offline.refuses(owner.workspace(of: id), .move)
            let other = tab.token(tradingPlacesAt: slot)
            let route = PaneDropRoute(
                offline: offline, isTiledHere: tab.isTreePane(token: token), tradesPlaces: other != nil)
            switch route {
            case .refused: break
            case .move: movePaneByHand(token, to: .tab(id), at: slot)
            case .place:
                if tab.place(pane: token, at: slot, focusing: true) != nil { NSSound.beep() }
            case .exchange:
                guard let other, let edge = tab.drawerEdge(token: token) else { return }
                switch movePane(other, to: .drawer(edge, of: id), following: false) {
                case .success(let landed): TabPlace(window: owner, id: landed).focus(token: token)
                case .failure(let refusal): owner.toasts.show(refusal.toast)
                }
            }
        }
        tab.onDrawerDrop = { [weak self] token, edge in
            guard let self, !owner.offline.refuses(owner.workspace(of: id), .move) else { return }
            movePaneByHand(token, to: .drawer(edge, of: id))
        }
    }

    func movePaneByHand(_ token: Int, to destination: PaneMove.Destination, at landing: PaneSlot = .rootEnd) {
        guard destination == .float else {
            if case .failure(let refusal) = movePane(token, to: destination, at: landing, following: true) {
                owner.toasts.show(refusal.toast)
            }
            return
        }
        Task { [weak owner] in
            guard let moved = await owner?.workspacesCoordinator.movePaneToFloat(token, following: true),
                case .failure(let refusal) = moved, let owner, !owner.didTearDown
            else { return }
            owner.toasts.show(refusal.toast)
        }
    }

    // `landing` is where the pane lands in a tab's layout. `movePaneToFloat` is the way to `.float`, since the pane's
    // server is told first.
    func movePane(
        _ token: Int, to destination: PaneMove.Destination, at landing: PaneSlot = .rootEnd, following: Bool
    ) -> Result<TabID, PaneMove.Refusal> {
        let page = owner.page(token: token).map { (tab: $0.tab, pane: $0.page) }
        guard let found = owner.pane(token: token) ?? page, let source = owner.controller(found.tab),
            let from = owner.workspace(of: found.tab)
        else { return .failure(.gone) }
        guard found.pane.location != .float else { return .failure(.float) }
        let isTiled = found.pane.location == .tree
        let target: TabController?
        let to: WorkspaceController
        var floatTab: TabID?
        switch destination {
        case .tab(let id):
            guard id != found.tab || !isTiled else { return .failure(.sameTab) }
            guard let controller = owner.controller(id), let workspace = owner.workspace(of: id) else {
                return .failure(.gone)
            }
            (target, to) = (controller, workspace)
        case .newTab(let id):
            guard let workspace = id.map(owner.workspace(id:)) ?? from else { return .failure(.gone) }
            (target, to) = (nil, workspace)
        case .drawer(let edge, let id):
            let tab = id ?? found.tab
            guard let controller = owner.controller(tab), let workspace = owner.workspace(of: tab) else {
                return .failure(.gone)
            }
            if controller === source, found.pane.drawer == edge { return .failure(.sameDrawer) }
            (target, to) = (controller, workspace)
        case .scratch(let id):
            let tab = id ?? found.tab
            guard let controller = owner.controller(tab), let workspace = owner.workspace(of: tab) else {
                return .failure(.gone)
            }
            if controller === source, found.pane.location == .scratch { return .failure(.sameScratch) }
            (target, to) = (controller, workspace)
        case .float:
            switch floatMove.target(of: token) {
            case .failure(let refusal): return .failure(refusal)
            case .success(let id):
                guard let controller = owner.controller(id), let workspace = owner.workspace(of: id) else {
                    return .failure(.gone)
                }
                (target, to) = (controller, workspace)
                floatTab = id
            }
        }
        let lastPane = lastPaneMove(
            token, leaving: found.tab, toNewTabBeside: target == nil && to === from,
            stayingInTab: floatTab == found.tab)
        if lastPane == .refused { return .failure(.onlyPane) }
        guard to.machineID == from.machineID else {
            return .failure(.otherMachine(to.machineID.map(MachineNames.name)))
        }
        if let machine = from.machineID.map(MachineNames.name), owner.offline.offlineState(from) != nil {
            return .failure(.offline(machine))
        }
        let slot = Slot(destination, from: found.tab)
        if let target {
            owner.layOutUnmounted(target)
            switch target === source || slot?.isScratch == true || floatTab != nil
                ? nil : target.arrivalRefusal(at: landing)
            {
            case .focusMode?: return .failure(.focusMode)
            case .some where slot == nil: return .failure(.noRoom)
            case .some, nil: break
            }
        }
        if isTiled, source.isSinglePane, target === source, let slot, occupant(of: slot) == nil {
            startShell(in: slot)
            guard occupant(of: slot) != nil else { return .failure(.notStarted) }
        }
        let displaced = slot.flatMap(occupant)
        let scratches = Set([found.tab, slot?.tab].compactMap(\.self).filter(owner.floats.showsScratch(in:)))
        let keepsTab = displaced == nil && lastPane == .keepsTab
        let emptiesTab = displaced == nil && lastPane == .closesTab
        let landed: TabID
        if case .tab(found.tab) = destination {
            guard moveToLayout(found.pane, of: found.tab, in: source, at: landing) else { return .failure(.noRoom) }
            landed = found.tab
        } else {
            let occupant = slot.flatMap(releaseOccupant)
            let left =
                keepsTab ? source.releaseLastPane(token) : lift(found.pane, from: found.tab, putting: occupant)
            guard let moved = left else {
                if let slot, let occupant { put(occupant, in: slot) }
                return .failure(.notStarted)
            }
            if let floatTab {
                landed = floatTab
                target?.receive(floats: [moved.pane] + moved.floats)
                moved.pane.content.view.setFrameSize(TabPlace.scratchSize(in: owner))
            } else {
                landed = land(moved, on: destination, at: landing, from: found.tab, in: to)
            }
            let changesLabel = slot?.isScratch == true || found.pane.location == .scratch
            if landed != found.tab || changesLabel {
                settle(moved, in: landed, of: to)
                if let occupant { settle(occupant, in: found.tab, of: from) }
            }
        }
        if landed == found.tab {
            for pane in [found.pane, displaced] { pane?.surfaceID.map(owner.attentionCoordinator.takeDownNotice) }
        }
        Log.info("pane moved to another container", category: .panes)
        if following, floatTab != nil, let surface = found.pane.surfaceID {
            TabPlace(window: owner, id: landed).focus(surface)
        } else if following {
            TabPlace(window: owner, id: landed).focus(token: token)
        } else {
            for tab in scratches where tab == owner.activeWorkspace.activeID { owner.floats.revealScratch(in: tab) }
        }
        if emptiesTab { owner.removeTab(found.tab, by: .agent) }
        owner.refreshWorkspaceNames()
        owner.renderTabBar()
        owner.attentionCoordinator.renderAttention()
        owner.attentionCoordinator.renderAgents()
        refreshPalette()
        owner.onLayoutChanged?()
        return .success(landed)
    }

    private func land(
        _ moved: TabController.Moved, on destination: PaneMove.Destination, at landing: PaneSlot = .rootEnd,
        from source: TabID, in workspace: WorkspaceController
    ) -> TabID {
        switch destination {
        case .drawer(let edge, let id):
            let tab = id ?? source
            put(moved, in: Slot(tab: tab, edge: edge))
            return tab
        case .scratch(let id):
            let tab = id ?? source
            put(moved, in: Slot(tab: tab, edge: nil))
            return tab
        case .tab(let id) where owner.controller(id)?.receive(moved.pane, floats: moved.floats, at: landing) == true:
            return id
        case .tab, .newTab, .float:
            return openTab(holding: moved.pane, floats: moved.floats, in: workspace)
        }
    }

    private func settle(_ moved: TabController.Moved, in tab: TabID, of workspace: WorkspaceController) {
        for float in moved.floats { float.surfaceID.map(owner.floats.hidePane) }
        settle([moved.pane] + moved.floats, in: tab, of: workspace)
    }

    // Panes that changed tab keep their attention, and their terminals take the new tab's labels.
    func settle(_ arrived: [PaneInTransit], in tab: TabID, of workspace: WorkspaceController) {
        for surface in arrived.compactMap(\.surfaceID) {
            owner.attentionCoordinator.takeDownNotice(of: surface)
            owner.attentionCoordinator.move(surface, to: tab)
        }
        let key = owner.controller(tab)?.key
        let scratch = owner.floats.scratch(in: tab)?.surface
        for surface in arrived.compactMap(\.content.terminal) {
            let labels =
                surface === scratch
                ? ServerLabel.forTool(tab: key, workspace: workspace.key)
                : ServerLabel.movingToPane(tab: key, workspace: workspace.key)
            owner.terminalServer?.label(surface, labels)
        }
    }

    // One place that holds a pane: a drawer of a tab, or its Scratch.
    private struct Slot {
        let tab: TabID
        let edge: DrawerEdge?

        var isScratch: Bool { edge == nil }

        init(tab: TabID, edge: DrawerEdge?) {
            self.tab = tab
            self.edge = edge
        }

        init?(_ destination: PaneMove.Destination, from source: TabID) {
            switch destination {
            case .drawer(let edge, let tab): self.init(tab: tab ?? source, edge: edge)
            case .scratch(let tab): self.init(tab: tab ?? source, edge: nil)
            case .tab, .newTab, .float: return nil
            }
        }
    }

    private func occupant(of slot: Slot) -> PaneHandle? {
        slot.edge.map { owner.controller(slot.tab)?.drawerHandle($0) } ?? owner.floats.scratch(in: slot.tab)
    }

    // The shell an empty drawer or Scratch starts when first shown.
    private func startShell(in slot: Slot) {
        guard let tab = owner.controller(slot.tab) else { return }
        if let edge = slot.edge { return tab.startDrawer(edge, command: nil, cwd: nil) }
        TabPlace.startScratch(in: tab, of: slot.tab, in: owner, command: nil, cwd: nil, on: tab.machine())
    }

    private func releaseOccupant(of slot: Slot) -> TabController.Moved? {
        if let edge = slot.edge { return owner.controller(slot.tab)?.releaseOccupant(of: edge) }
        return liftScratch(of: slot.tab)
    }

    private func liftScratch(of tab: TabID) -> TabController.Moved? {
        guard let pane = owner.floats.releaseScratch(in: tab) else { return nil }
        return (pane, owner.controller(tab)?.releaseFloats(following: pane.token) ?? [])
    }

    private func put(_ moved: TabController.Moved, in slot: Slot) {
        guard let tab = owner.controller(slot.tab) else { return }
        if let edge = slot.edge { return tab.receive(moved, in: edge) }
        owner.floats.receiveScratch(
            moved.pane, in: slot.tab, on: tab.machine(), size: TabPlace.scratchSize(in: owner))
        tab.receive(floats: moved.floats)
    }

    // `arriving` takes the exact place the pane leaves.
    private func lift(
        _ pane: PaneHandle, from id: TabID, putting arriving: TabController.Moved?
    ) -> TabController.Moved? {
        guard pane.location == .scratch else {
            let tab = owner.controller(id)
            return arriving.map { tab?.exchange(pane: pane.token, for: $0) } ?? tab?.release(pane: pane.token)
        }
        let left = liftScratch(of: id)
        if left != nil, let arriving { put(arriving, in: Slot(tab: id, edge: nil)) }
        return left
    }

    private func moveToLayout(_ pane: PaneHandle, of id: TabID, in tab: TabController, at landing: PaneSlot) -> Bool {
        guard pane.location == .scratch else { return tab.moveToLayout(drawerPane: pane.token, at: landing) == nil }
        tab.exitZoomIfNeeded(animated: false)
        guard tab.arrivalRefusal(at: landing) == nil, let left = owner.floats.releaseScratch(in: id),
            let workspace = owner.workspace(of: id)
        else { return false }
        guard tab.receive(left, floats: [], at: landing) else {
            put((left, []), in: Slot(tab: id, edge: nil))
            return false
        }
        settle([left], in: id, of: workspace)
        return true
    }

    // Joins the end of the tab's layout, or opens beside it as a tab when it has no room.
    func joinLayout(_ pane: PaneInTransit, of id: TabID) {
        guard let workspace = owner.workspace(of: id) else { return }
        owner.controller(id).map(owner.layOutUnmounted)
        let landed = land((pane, []), on: .tab(id), from: id, in: workspace)
        settle([pane], in: landed, of: workspace)
        owner.renderTabBar()
        owner.onLayoutChanged?()
    }

    private func openTab(
        holding pane: PaneInTransit, floats: [PaneInTransit], in workspace: WorkspaceController
    ) -> TabID {
        Log.info("tab opened", category: .tabs)
        let id = owner.mintTabID()
        workspace.append(id)
        let controller = owner.makeController(
            cwd: pane.cwd ?? workspace.folder, in: workspace, tab: nil, mainPane: nil, arriving: pane)
        workspace.setController(controller, for: id)
        owner.wire(controller, id: id)
        controller.start()
        controller.receive(floats: floats)
        owner.layOutUnmounted(controller)
        return id
    }
}
