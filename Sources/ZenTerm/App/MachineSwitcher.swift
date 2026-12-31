import AppKit
import TabKit
import TerminalKit
import ZenTermCore

// Shows the machine a sidebar tile names: its last workspace here, or its empty state.
@MainActor
final class MachineSwitcher {
    unowned let owner: WindowController
    // Stands for a machine with nothing open. It holds no tabs and is never in the window's workspaces.
    private var standIn: WorkspaceController?
    private var lastShown: WorkspaceID?
    private var lastShownByMachine: [String?: WorkspaceID] = [:]
    private var openings = MachineOpenings()
    private var emptyView: MachineEmptyView?
    private var isSettling = false

    init(owner: WindowController) {
        self.owner = owner
        lastShown = owner.activeWorkspace.id
        lastShownByMachine[owner.activeWorkspace.machineID] = owner.activeWorkspace.id
    }

    var isOnEmptyMachine: Bool { standIn != nil && owner.activeWorkspace === standIn }

    // The empty state is not saved, so a relaunch opens on the last workspace with every machine listed.
    var savedView: (scope: SidebarMachineScope, workspace: UUID) {
        guard isOnEmptyMachine else { return (owner.sidebar.chosenScope, owner.activeWorkspace.key) }
        return (.all, (lastWorkspace ?? owner.activeWorkspace).key)
    }

    private var lastWorkspace: WorkspaceController? {
        owner.workspaces.first { $0.id == lastShown } ?? owner.workspaces.first
    }

    func blocks(_ chord: KeyAction) -> Bool {
        guard isOnEmptyMachine, !chord.worksOnEmptyMachine else { return false }
        return !(owner.floats.isOpen && chord.acts(onShownFloat: owner.floats.activeID))
    }

    func noteShown(_ workspace: WorkspaceController) {
        guard workspace !== standIn else { return }
        standIn = nil
        lastShown = workspace.id
        lastShownByMachine[workspace.machineID] = workspace.id
    }

    func pick(_ scope: SidebarMachineScope) {
        guard case .machine(let id) = scope else {
            if isOnEmptyMachine, let lastWorkspace { owner.activate(lastWorkspace.id, transition: .instant) }
            return
        }
        guard owner.activeWorkspace.machineID != id else { return }
        if let next = resuming(id) { return owner.activate(next) }
        owner.leaveOverlays()
        owner.show(emptyWorkspace(on: id), transition: .instant)
    }

    // A machine left with nothing open keeps the window, so the next key never lands on another machine.
    func successor(to closed: WorkspaceController, landing: WorkspaceController) -> WorkspaceController {
        guard owner.sidebar.shownScope == .machine(closed.machineID), landing.machineID != closed.machineID else {
            return landing
        }
        return emptyWorkspace(on: closed.machineID)
    }

    // Deferred: a workspace arrives before its tabs do, and the opening that made it may show it first.
    func machinesRendered() {
        guard isOnEmptyMachine, !isSettling else { return }
        isSettling = true
        DispatchQueue.main.async { [weak self] in
            self?.isSettling = false
            self?.settle()
        }
    }

    private func settle() {
        guard isOnEmptyMachine, !owner.didTearDown else { return }
        let machine = owner.activeWorkspace.machineID
        if !owner.sidebar.offersTile(of: machine) {
            if let lastWorkspace { owner.show(lastWorkspace, transition: .instant) }
        } else if let id = resuming(machine), let arrived = owner.workspace(id: id) {
            owner.show(arrived, transition: .instant)
        } else {
            refreshEmptyView()
        }
    }

    private func resuming(_ machine: String?) -> WorkspaceID? {
        let here = owner.order.sections.first { $0.machine == machine }?.entries.compactMap(\.workspaceID) ?? []
        return here.first { $0 == lastShownByMachine[machine] } ?? here.first
    }

    private func emptyWorkspace(on machine: String?) -> WorkspaceController {
        let tab = owner.mintTabID()
        let workspace = WorkspaceController(
            id: owner.mintWorkspaceID(), isConfigured: false, name: owner.sidebar.machineTitle(machine),
            folder: ShellLaunch.defaultCWD, firstTab: tab, machineID: machine)
        workspace.close(tab)
        standIn = workspace
        openings.forgetFailure(on: machine)
        return workspace
    }

    private func isShowingEmpty(_ machine: String?) -> Bool {
        isOnEmptyMachine && owner.activeWorkspace.machineID == machine
    }

    func isWaiting(on machine: String?) -> Bool { isShowingEmpty(machine) && openings.isWaiting(on: machine) }

    func beginOpening(on machine: String?) -> Bool {
        guard isShowingEmpty(machine), openings.begin(on: machine) else { return false }
        refreshEmptyView()
        return true
    }

    func endOpening(on machine: String?) {
        openings.end(on: machine)
        refreshEmptyView()
    }

    func refuse(_ refusal: ToastContent, on machine: String?) {
        guard isShowingEmpty(machine) else { return owner.showToast(refusal) }
        openings.fail(on: machine, because: refusal.message ?? refusal.title)
        refreshEmptyView()
    }

    // The panel to mount in place of a tab's canvas. Nil when a workspace is on screen.
    func emptyCanvas() -> NSView? {
        owner.dock.isHidden = isOnEmptyMachine
        guard isOnEmptyMachine else {
            emptyView = nil
            return nil
        }
        let view = MachineEmptyView(
            machine: owner.activeWorkspace.name, icon: MachineAppearance.load(owner.activeWorkspace.machineID).icon
        ) { [weak self] in self?.owner.workspacesCoordinator.newWorkspace() }
        emptyView = view
        refreshEmptyView()
        return PanelHostView(content: view, fillsContent: true) { [weak view] in view?.takeFocus() }
    }

    func focusEmptyView() { emptyView?.takeFocus() }

    private func refreshEmptyView() {
        guard isOnEmptyMachine else { return }
        let machine = owner.activeWorkspace.machineID
        let needsUpdate = owner.newerLayoutMachines?().contains { $0 == machine } == true
        emptyView?.state = openings.state(on: machine, needsUpdate: needsUpdate)
    }
}
