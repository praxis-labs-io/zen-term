import TabKit
import ZenTermCore

// Gathers what Move Pane To and Move Tab To offer, and performs the pick.
@MainActor
final class MovePickers {
    struct RecentTabs: Equatable {
        private(set) var tabs: [TabID] = []

        mutating func noteShown(_ tab: TabID?) {
            guard let tab, tabs.first != tab else { return }
            tabs.removeAll { $0 == tab }
            tabs.insert(tab, at: 0)
        }
    }

    private unowned let owner: WindowController
    // Newest first. It starts empty at each launch.
    private var recent = RecentTabs()

    init(owner: WindowController) {
        self.owner = owner
    }

    func noteShown(_ tab: TabID?) { recent.noteShown(tab) }

    func toggle(_ command: ReservedChord) {
        let kind: ModalKind = command == .moveTabTo ? .moveTab : .movePane
        if owner.modal?.kind == kind { return owner.closeModal() }
        let workspace = owner.activeWorkspace
        guard let tab = workspace.activeID else { return }
        if kind == .moveTab { return openTabPicker(moving: tab) }
        guard !owner.offline.refuses(workspace, .move), let controller = workspace.activeController else { return }
        if let pane = controller.focusedPaneToken {
            present(
                paneSections(moving: pane, in: tab, of: workspace), as: kind, noneText: "No place to move this pane"
            ) {
                [weak owner] target in
                guard case .pane(let destination) = target else { return }
                owner?.workspacesCoordinator.movePaneByHand(pane, to: destination)
            }
        }
    }

    func canMove(_ tab: TabID) -> Bool { !destinations(for: tab).isEmpty }

    func openTabPicker(moving tab: TabID) {
        guard let workspace = owner.workspace(of: tab), !owner.offline.refuses(workspace, .move) else { return }
        owner.forms.cancelConfirm()
        if let modal = owner.modal, !(modal.overlay is PaletteOverlay) { owner.closeModal() }
        if owner.floats.isOpen { owner.floats.removePresentation() }
        present(
            destinations(for: tab), as: .moveTab, answering: tab, noneText: "No other workspace on this machine"
        ) { [weak owner] target in
            guard case .workspace(let id) = target else { return }
            owner?.workspacesCoordinator.moveTab(tab, to: id, following: true)
        }
    }

    private func destinations(for tab: TabID) -> [MoveDestinations.Section] {
        guard let workspace = owner.workspace(of: tab) else { return [] }
        return MoveDestinations.forTab(in: workspace.id, among: workspaces { _, _ in true })
    }

    private func present(
        _ sections: [MoveDestinations.Section], as kind: ModalKind, answering tab: TabID? = nil, noneText: String,
        perform: @escaping (MoveDestinations.Target) -> Void
    ) {
        let picker = MovePickerOverlay(
            sections: sections, noneText: noneText,
            onChoose: { [weak owner] target in
                owner?.closeModal()
                perform(target)
            },
            onDismiss: { [weak owner] in owner?.closeModal() })
        owner.presentModal(picker, kind: kind, answering: tab)
    }

    private func paneSections(moving pane: Int, in tab: TabID, of workspace: WorkspaceController) -> [MoveDestinations
        .Section]
    {
        guard let controller = owner.controller(tab) else { return [] }
        let drawers = DrawerEdge.allCases.compactMap(controller.drawerHandle)
        let occupants = drawers.compactMap { handle in handle.drawer.map { ($0, name(of: handle)) } }
        let drawer = drawers.first { $0.token == pane }?.drawer
        let source = MoveDestinations.Source(
            tab: tab, workspace: workspace.id, drawer: drawer,
            layoutTakesPane: drawer.map(controller.layoutTakesDrawerPane) ?? true,
            takesNewTabHere: owner.workspacesCoordinator.lastPaneMove(pane, leaving: tab, toNewTabBeside: true)
                != .refused,
            occupants: Dictionary(uniqueKeysWithValues: occupants),
            scratchOccupant: owner.floats.scratch(in: tab).map(name), floatAgent: floatAgent(of: pane))
        return MoveDestinations.forPane(
            source, in: workspaces { machine, tab in machine == workspace.machineID && takesPane(tab) },
            recent: recent.tabs)
    }

    private func floatAgent(of token: Int) -> String? {
        guard case .success = owner.workspacesCoordinator.floatMove.target(of: token) else { return nil }
        return owner.pane(token: token)?.pane.record.parent.flatMap { owner.pane(token: $0) }.map { name(of: $0.pane) }
    }

    private func workspaces(takesPane: (_ machine: String?, TabID) -> Bool) -> [MoveDestinations.Workspace] {
        owner.workspaces.map { workspace in
            MoveDestinations.Workspace(
                id: workspace.id, name: workspace.name, machine: workspace.machineID,
                tabs: workspace.tabIDs.map { id in
                    MoveDestinations.Tab(
                        id: id, title: owner.title(of: id), takesPane: takesPane(workspace.machineID, id))
                })
        }
    }

    private func takesPane(_ tab: TabID) -> Bool {
        guard let controller = owner.controller(tab) else { return false }
        owner.layOutUnmounted(controller)
        return controller.arrivalRefusal == nil
    }

    private func name(of pane: PaneHandle) -> String {
        if let name = pane.record.name, !name.isEmpty { return name }
        switch pane.content {
        case .terminal(let surface):
            let running = pane.surfaceID.map {
                AgentPanes.running($0, surface, in: owner.attentionCoordinator)
            }
            return (running ?? RunningProgram(in: surface)).name
        case .page(let page): return pageTitle(title: page.title)
        }
    }
}
