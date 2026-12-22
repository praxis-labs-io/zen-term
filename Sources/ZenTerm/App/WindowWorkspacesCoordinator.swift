import AppLog
import Foundation
import ServerKit
import TabKit
import TerminalKit
import WorktreeKit

@MainActor
final class WindowWorkspacesCoordinator {
    private unowned let owner: WindowController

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
        moveWorkspace(workspace.id, by: step)
    }

    // False when it is already at that end of its machine's section.
    @discardableResult
    func moveWorkspace(_ id: WorkspaceID, by step: Int) -> Bool {
        guard let moved = WorkspaceOrder.moving(id, by: step, in: owner.workspaces) else { return false }
        Log.info("workspace moved", category: .workspace)
        arrange(moved)
        return true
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

    func moveFocusedPaneToNewTab() {
        let workspace = owner.activeWorkspace
        guard !owner.offline.refuses(workspace, .move), let tab = workspace.activeController else { return }
        guard let pane = tab.focusedTiledPane else { return owner.toasts.show(PaneMove.Refusal.drawer.toast) }
        movePaneByHand(pane, to: .newTab(in: nil))
    }

    // A person's move takes focus, and one that would end what its tab is running asks first, as a close does.
    func movePaneByHand(_ token: Int, to destination: PaneMove.Destination) {
        switch movePane(token, to: destination, following: true) {
        case .success: break
        case .failure(.endsWork(let close)):
            guard let tab = owner.pane(token: token)?.tab ?? owner.page(token: token)?.tab else { return }
            owner.forms.presentConfirm(PaneMove.Refusal.confirm(ending: close), scope: .tab(tab)) { [weak self] in
                guard let self else { return }
                if case .failure(let refusal) = movePane(token, to: destination, following: true, force: true) {
                    owner.toasts.show(refusal.toast)
                }
            }
        case .failure(let refusal): owner.toasts.show(refusal.toast)
        }
    }

    // The pane leaves its tab as a close takes it, with what it shows still running, and joins the end of the
    // target's root run as an ordinary pane. Its float panes go with it. A tab it empties closes, and so does a
    // workspace that tab empties. `following` shows the pane where it lands and gives it the keyboard.
    func movePane(
        _ token: Int, to destination: PaneMove.Destination, following: Bool, force: Bool = false
    ) -> Result<TabID, PaneMove.Refusal> {
        let page = owner.page(token: token).map { (tab: $0.tab, pane: $0.page) }
        guard let found = owner.pane(token: token) ?? page, let source = owner.controller(found.tab),
            let from = owner.workspace(of: found.tab)
        else { return .failure(.gone) }
        switch found.pane.location {
        case .drawer: return .failure(.drawer)
        case .float: return .failure(.float)
        case .tree: break
        }
        let target: TabController?
        let to: WorkspaceController
        switch destination {
        case .tab(let id):
            guard id != found.tab else { return .failure(.sameTab) }
            guard let controller = owner.controller(id), let workspace = owner.workspace(of: id) else {
                return .failure(.gone)
            }
            (target, to) = (controller, workspace)
        case .newTab(let id):
            guard let workspace = id.map(owner.workspace(id:)) ?? from else { return .failure(.gone) }
            if workspace === from, source.isSinglePane { return .failure(.onlyPane) }
            (target, to) = (nil, workspace)
        }
        guard to.machineID == from.machineID else {
            return .failure(.otherMachine(to.machineID.map(MachineNames.name)))
        }
        if let machine = from.machineID.map(MachineNames.name), owner.offline.offlineState(from) != nil {
            return .failure(.offline(machine))
        }
        if let target {
            owner.layOutUnmounted(target)
            switch target.arrivalRefusal {
            case .focusMode?: return .failure(.focusMode)
            case .some: return .failure(.noRoom)
            case nil: break
            }
        }
        let emptiesTab = source.isSinglePane
        if emptiesTab, !force, let stakes = owner.closeStakes(tab: found.tab, sparingWorkOf: token), stakes.needsForce {
            return .failure(.endsWork(stakes.refusal(closing: "that tab")))
        }
        guard let moved = source.release(pane: token) else { return .failure(.notStarted) }
        Log.info("pane moved to another tab", category: .panes)
        for float in moved.floats { float.surfaceID.map(owner.floats.hidePane) }
        let landed: TabID
        if case .tab(let id) = destination, let target, target.receive(moved.pane, floats: moved.floats) {
            landed = id
        } else {
            landed = openTab(holding: moved.pane, floats: moved.floats, in: to)
        }
        let arrived = [moved.pane] + moved.floats
        for surface in arrived.compactMap(\.surfaceID) { owner.attentionCoordinator.move(surface, to: landed) }
        let labels = ServerLabel.forPane(tab: owner.controller(landed)?.key, workspace: to.key)
        for surface in arrived.compactMap(\.content.terminal) { owner.terminalServer?.label(surface, labels) }
        if following {
            owner.reveal(landed)
            owner.controller(landed)?.focusPane(token: token)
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
