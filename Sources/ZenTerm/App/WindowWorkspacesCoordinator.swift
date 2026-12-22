import AppLog
import Foundation
import LayoutKit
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

    // Open tabs another writer moved to another of `layouts`, by tab key. One its own workspace still lists stays,
    // since a merge can leave one key in two workspaces.
    func tabsMovedElsewhere(in layouts: [LayoutDocument.Workspace], on machine: String?) -> [UUID: TabID] {
        let listed = Dictionary(layouts.map { ($0.key, Set($0.tabs.map(\.key))) }) { first, _ in first }
        let everywhere = Set(listed.values.joined())
        let moved = owner.workspaces.filter { $0.machineID == machine }.flatMap { workspace in
            workspace.tabIDs.compactMap { id in workspace.controller(id).map { ($0.key, id) } }.filter { key, _ in
                everywhere.contains(key) && listed[workspace.key]?.contains(key) != true
            }
        }
        return Dictionary(moved) { first, _ in first }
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
}
