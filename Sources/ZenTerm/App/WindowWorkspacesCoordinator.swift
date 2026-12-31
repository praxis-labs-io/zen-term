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
    let floatMoves = PaneParentRequests<Result<TabID, PaneMove.Refusal>>()

    init(owner: WindowController) {
        self.owner = owner
    }

    func foldedMachines(in order: WorkspaceOrder) -> Set<String?> {
        if case .machine(let id) = owner.sidebar.shownScope {
            return Set(order.sections.map(\.machine)).subtracting([id])
        }
        return order.foldedMachines(machines: owner.listMachines?() ?? [], folds: owner.sidebar.folds)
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

    func openConfiguredWorkspace(
        _ ws: Workspace, origin: WorktreeOrigin? = nil, firstProgram: PaneProgram? = nil
    ) -> WorkspaceID {
        let launch = firstProgram == nil ? ws : Workspace(title: ws.title, path: ws.path, tabs: [], env: ws.env)
        return appendWorkspace(
            named: ws.title, at: ws.path, config: launch, origin: origin, firstProgram: firstProgram
        ).id
    }

    func openUnconfiguredWorkspace(
        at folder: URL, named name: String? = nil, firstProgram: PaneProgram? = nil
    ) -> WorkspaceID {
        appendWorkspace(named: name, at: folder, config: nil, firstProgram: firstProgram).id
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
        if let refusal = refusal(on: id) { return owner.machines.refuse(refusal, on: id) }
        let isPlain = name == nil && config == nil && filling == nil
        if isPlain, owner.machines.isWaiting(on: id) { return }
        let showsWait = config == nil && owner.machines.beginOpening(on: id)
        let askedFrom = (owner.activeWorkspace.id, owner.activeWorkspace.activeID)
        MachineWorkspaces.folder(of: config, on: id, among: owner.listMachines?() ?? []) { [weak self] folder in
            guard let self else { return }
            if showsWait { owner.machines.endOpening(on: id) }
            if let refusal = refusal(on: id) { return owner.machines.refuse(refusal, on: id) }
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

    func slide(to new: WorkspaceID) -> WindowController.MountTransition {
        let line = owner.order.navigableWorkspaces
        guard let from = line.firstIndex(of: owner.activeWorkspace.id), let to = line.firstIndex(of: new), from != to
        else { return .instant }
        return .slide(from: to > from ? .fromBottom : .fromTop)
    }

    func activateFromSidebar(_ row: SidebarRowID) {
        owner.sidebar.hideReveal()
        switch row {
        case .workspace(let id):
            guard id != owner.activeWorkspace.id else { return owner.restoreFocusToActive() }
            owner.activate(id)
        case .ghost(_, machine: _?): return
        case .ghost(let path, machine: nil): openGhost(at: path)
        }
    }

    private func openGhost(at path: String) {
        guard let parent = ghostParent(at: path) else { return }
        ConfigLoader.loadWorkspaces { [weak self] entries in
            self?.openWorkspace(entries.first { $0.path.standardizedFileURL.path == path } ?? parent)
        }
    }

    func ghostParent(at path: String, on machine: String? = nil) -> Workspace? {
        owner.workspaces.lazy.filter { $0.machineID == machine }.compactMap(\.origin?.parent).first {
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
        place(controller)
        relabel(controller, tab: id, into: target)
        return true
    }

    func dismissOverShowingTab() {
        if owner.floats.isOpen { owner.floats.removePresentation() }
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
        on machineID: String? = nil, firstProgram: PaneProgram? = nil
    ) -> WorkspaceController {
        Log.info("workspace opened", category: .workspace)
        let tabs = (0..<(config?.tabs.count ?? 1)).map { _ in owner.mintTabID() }
        let workspace = WorkspaceController(
            id: owner.mintWorkspaceID(), isConfigured: config != nil, name: name, folder: folder, firstTab: tabs[0],
            origin: origin, machineID: machineID, machineConfig: machineID.flatMap { _ in config })
        owner.appendWorkspace(workspace)
        for (index, tab) in tabs.enumerated() {
            if index > 0 { workspace.append(tab) }
            owner.installController(
                id: tab, in: workspace, cwd: folder, command: index == 0 ? firstProgram : nil,
                config: config, tab: index)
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
        case .movePaneToFloat: movePaneByHand(pane, to: .float(over: nil))
        default: movePaneByHand(pane, to: .newTab(in: nil))
        }
    }

    func lastPaneMove(_ token: Int, leaving tab: TabID, toNewTabBeside: Bool) -> LastPaneMove? {
        guard let source = owner.controller(tab) else { return nil }
        let pane = PaneMovePlan.Pane(
            token: token, tab: tab, isOnlyTiled: source.isSinglePane && source.isTreePane(token: token),
            floats: source.floats(following: token))
        return .of(pane, toNewTabBeside: toNewTabBeside, closeStakes: closeStakes)
    }

    private func closeStakes(tab: TabID, leaving: Set<Int>) -> CloseStakes? {
        owner.controlCoordinator.closeStakes(tab: tab, leaving: leaving)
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
                switch movePane(other, to: .drawer(edge, of: id), following: false, animationLead: token) {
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
        guard case .float = destination else {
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
        _ token: Int, to destination: PaneMove.Destination, at landing: PaneSlot = .rootEnd, following: Bool,
        animationLead: Int? = nil
    ) -> Result<TabID, PaneMove.Refusal> {
        let page = owner.page(token: token).map { (tab: $0.tab, pane: $0.page) }
        guard let found = owner.pane(token: token) ?? page, let source = owner.controller(found.tab) else {
            return .failure(.gone)
        }
        let pane = PaneMovePlan.Pane(
            token: token, tab: found.tab, location: found.pane.location,
            isOnlyTiled: found.pane.location == .tree && source.isSinglePane,
            floats: source.floats(following: token))
        let plan: PaneMovePlan
        switch PaneMovePlan.decide(moving: pane, to: destination, at: landing, following: following, in: moveWindow) {
        case .failure(let refusal): return .failure(refusal)
        case .success(let decided): plan = decided
        }
        guard let targetWorkspace = owner.workspace(id: plan.workspace) else { return .failure(.gone) }
        plan.place.tab.flatMap(owner.controller).map(owner.layOutUnmounted)
        let transfersToShownFloat = plan.showsTransferredFloat(in: owner.activeWorkspace.activeID)
        let flight = transfersToShownFloat ? TabPaneFlight(in: owner.window, tab: source, moving: token) : nil
        let auxiliary = AuxiliaryPaneFlight(plan, in: owner, tab: source, leading: animationLead ?? token)
        let handed: PaneHandover.Handed
        switch handover(openingIn: targetWorkspace).perform(plan, moving: found.pane, transferring: auxiliary != nil) {
        case .failure(let refusal): return .failure(refusal)
        case .success(let done): handed = done
        }
        for arrival in handed.relabeled {
            owner.workspace(of: arrival.tab).map { settle(arrival.moved, in: arrival.tab, of: $0) }
        }
        handed.surfaces.forEach(owner.attentionCoordinator.takeDownNotice)
        Log.info("pane moved to another container", category: .panes)
        let arrived = TabPlace(window: owner, id: handed.tab)
        switch plan.focus {
        case .pane:
            if case .float = plan.place, let surface = found.pane.surfaceID {
                arrived.focus(surface, transferringPane: flight != nil)
                if let flight, let overlay = owner.floats.paneOverlay(surface, in: handed.tab) {
                    flight.play(including: [token: overlay.cardView], pointerOverlay: overlay)
                }
            } else {
                arrived.focus(token: token, transferringScratch: auxiliary != nil && plan.touchesScratch)
            }
        case .scratch(let tab): owner.floats.revealScratch(in: tab, transferring: auxiliary != nil)
        case .stays: break
        }
        if handed.tab == found.tab { auxiliary?.play() }
        if plan.sourceTab == .closes { owner.removeTab(found.tab, by: .agent) }
        owner.refreshWorkspaceNames()
        owner.renderTabBar()
        owner.attentionCoordinator.renderAttention()
        owner.attentionCoordinator.renderAgents()
        refreshPalette()
        owner.onLayoutChanged?()
        return .success(handed.tab)
    }

    private var moveWindow: PaneMovePlan.Window {
        let place = { [owner] (workspace: WorkspaceController) in
            PaneMovePlan.Workspace(
                id: workspace.id, machine: workspace.machineID,
                offlineMachine: owner.offline.offlineState(workspace) == nil
                    ? nil : workspace.machineID.map(MachineNames.name))
        }
        return PaneMovePlan.Window(
            workspaceHolding: { [owner] in
                owner.controller($0) == nil ? nil : owner.workspace(of: $0).map(place)
            },
            workspace: { [owner] in owner.workspace(id: $0).map(place) },
            holdsPane: { [owner] in
                PaneHandover.occupant(of: $0, tab: { owner.controller($0) }, floats: owner.floats) != nil
            },
            arrivalRefusal: { [owner] in
                guard let target = owner.controller($0) else { return nil }
                owner.layOutUnmounted(target)
                return target.arrivalRefusal(at: $1)
            },
            closeStakes: closeStakes,
            shownScratch: owner.activeWorkspace.activeID.flatMap { owner.floats.showsScratch(in: $0) ? $0 : nil })
    }

    private func handover(openingIn workspace: WorkspaceController) -> PaneHandover {
        PaneHandover(
            tab: { [owner] in owner.controller($0) }, floats: owner.floats,
            floatSize: { [owner] in TabPlace.scratchSize(in: owner) },
            startShell: { [self] in startShell(in: $0) },
            openTab: { [self] in openTab(holding: $0, in: workspace) })
    }

    private func settle(_ moved: TabController.Moved, in tab: TabID, of workspace: WorkspaceController) {
        for float in moved.floats { float.surfaceID.map(owner.floats.removePanePresentation) }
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

    // The shell an empty drawer or Scratch starts when first shown.
    private func startShell(in container: SinglePaneContainer) {
        guard let tab = owner.controller(container.tab) else { return }
        if let edge = container.drawer { return tab.startDrawer(edge, command: nil, cwd: nil) }
        TabPlace.startScratch(in: tab, of: container.tab, in: owner, command: nil, cwd: nil, on: tab.machine())
    }

    // Joins the end of the tab's layout, or opens beside it as a tab when it has no room.
    func joinLayout(_ pane: PaneInTransit, of id: TabID) {
        guard let workspace = owner.workspace(of: id) else { return }
        owner.controller(id).map(owner.layOutUnmounted)
        let landed = handover(openingIn: workspace).land((pane, []), at: .layout(id, .rootEnd))
        settle([pane], in: landed, of: workspace)
        owner.renderTabBar()
        owner.onLayoutChanged?()
    }

    private func openTab(holding moved: TabController.Moved, in workspace: WorkspaceController) -> TabID {
        Log.info("tab opened", category: .tabs)
        let id = owner.mintTabID()
        workspace.append(id)
        let controller = owner.makeController(
            cwd: moved.pane.cwd ?? workspace.folder, in: workspace, tab: nil, mainPane: nil, arriving: moved.pane)
        workspace.setController(controller, for: id)
        owner.wire(controller, id: id)
        controller.start()
        controller.receive(floats: moved.floats)
        owner.layOutUnmounted(controller)
        return id
    }
}
