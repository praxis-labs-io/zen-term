import AppKit
import TabKit

import struct ZenTermCore.WorkspaceOrder

// Runs one window's drags of a pane, a tab and a workspace over its tab bar and its nav, and performs their drops
// through the moves the commands use.
@MainActor
final class NavDrags {
    private enum Dragged {
        case pane(Int)
        case tab(TabID)
        case workspace(SidebarRowID)
    }

    private unowned let owner: WindowController
    private var drag: NavDrag?
    private var dragged: Dragged?
    // The tab on screen, whose layout previews a dragged pane too. Holding the pane over a chip or a row changes it.
    private var layout: TabController?
    private var coversPanes = false
    private var opensTabHere = true
    private var arrivals: [TabID: NavDropPlan.Arrival] = [:]

    init(owner: WindowController) {
        self.owner = owner
        owner.tabBar.onDrag = { [weak self] in self?.follow(.tab($0), $1, at: $2) }
        owner.sidebar.view.onDragWorkspace = { [weak self] in self?.follow(.workspace($0), $1, at: $2) }
    }

    func connect(_ tab: TabController, id: TabID) {
        tab.onPaneDrag = { [weak self, weak tab] token, phase, point in
            guard let self, let tab else { return }
            if phase == .began { return begin(token, in: tab, at: point) }
            follow(nil, phase, at: point)
        }
        tab.onPaneTokensReleased = { [weak self] tokens in
            guard let self else { return }
            owner.workspace(of: id)?.recipeReadEnded(panes: Set(tokens))
            if case .pane(let token) = dragged, tokens.contains(token) { cancel() }
            owner.controlCoordinator.paneTokensReleased(tokens)
        }
    }

    // A tab that refuses the drag says why, and nothing drags.
    private func begin(_ token: Int?, in tab: TabController, at point: NSPoint) {
        guard let token else { return }
        tab.dragPane(token, .began, at: point)
        guard tab.paneDrag != nil else { return }
        layout = tab
        let leaving = holder(of: token).flatMap {
            owner.workspacesCoordinator.lastPaneMove(token, leaving: $0, toNewTabBeside: true)
        }
        opensTabHere = leaving != .refused
        start(.pane(token))
    }

    private func start(_ item: Dragged) {
        guard let host = owner.window.contentView else { return }
        dragged = item
        arrivals = [:]
        drag = NavDrag(
            over: host, carrying: carried(item), clock: WindowController.clock,
            answer: { [weak self] point in
                guard let self, let plan = plan(of: item, in: host) else { return NavDropPlan.Answer() }
                coversPanes = plan.coversPanes(at: point)
                return plan.answer(at: point)
            },
            show: { [weak self] in self?.show($0) })
    }

    // `item` is what a tab chip or a nav row starts dragging. A pane begins through its tab.
    private func follow(_ item: Dragged?, _ phase: DragHandle.Phase, at point: NSPoint) {
        switch phase {
        case .began:
            guard let item, !owner.offline.refuses(home(of: item), .move) else { return }
            start(item)
        case .moved:
            lastPoint = point
            drag?.move(to: point)
            guard case .pane(let token) = dragged else { return }
            if coversPanes { layout?.paneDrag?.leave() } else { layout?.dragPane(token, .moved, at: point) }
        case .ended:
            guard let drag, let dragged else { return }
            let landing = drag.end(at: point)
            if case .pane(let token) = dragged {
                layout?.dragPane(token, coversPanes ? .cancelled : .ended, at: point)
            }
            finish()
            if let landing { perform(landing, of: dragged) }
        case .cancelled:
            cancel()
        }
    }

    private var lastPoint = NSPoint.zero

    private func cancel() {
        if case .pane(let token) = dragged { layout?.dragPane(token, .cancelled, at: .zero) }
        finish()
    }

    private func finish() {
        drag = nil
        dragged = nil
        layout = nil
    }

    private func carried(_ item: Dragged) -> DragTooltip? {
        switch item {
        case .pane(let token): layout?.carried(pane: token)
        case .tab(let id): owner.tabBar.carried(id)
        case .workspace(let row): owner.sidebar.view.carried(row)
        }
    }

    private func home(of item: Dragged) -> WorkspaceController? {
        switch item {
        case .pane(let token): return holder(of: token).flatMap(owner.workspace(of:))
        case .tab(let id): return owner.workspace(of: id)
        case .workspace(let row): return WorkspaceOrder.member(at: row, in: owner.workspaces)
        }
    }

    private func holder(of token: Int) -> TabID? { owner.pane(token: token)?.tab ?? owner.page(token: token)?.tab }

    // A tab's drag goes on over the workspace that shows, and a pane's in the layout of the tab that shows.
    private func show(_ place: NavDropPlan.Place) {
        guard let drag else { return }
        if case .tab = dragged, case .workspace(let id) = place {
            owner.activate(id)
            drag.move(to: lastPoint)
        }
        guard case .pane(let token) = dragged else { return }
        layout?.dragPane(token, .cancelled, at: lastPoint)
        switch place {
        case .tab(let id): owner.reveal(id)
        case .workspace(let id): owner.activate(id)
        }
        arrivals = [:]
        layout = owner.activeController
        layout?.dragPane(token, .began, at: lastPoint)
        drag.move(to: lastPoint)
    }

    private func perform(_ drop: NavDropPlan.Drop, of item: Dragged) {
        let moves = owner.workspacesCoordinator
        switch (item, drop) {
        case (.pane(let token), .into(.tab(let id))): moves.movePaneByHand(token, to: .tab(id))
        case (.pane(let token), .into(.workspace(let id))): moves.movePaneByHand(token, to: .newTab(in: id))
        case (.tab(let id), .into(.workspace(let target))): moves.moveTab(id, to: target, following: true)
        case (.tab(let id), .step(let step)): moves.stepTab(id, by: step)
        case (.workspace(let row), .step(let step)): moves.moveWorkspace(row, by: step)
        case (.tab, .into(.tab)), (.workspace, .into), (.pane, .step): break
        }
    }

    // Nil once what is dragged has closed.
    private func plan(of dragged: Dragged, in view: NSView) -> NavDropPlan? {
        guard let home = home(of: dragged) else { return nil }
        let item: NavDropPlan.Item
        var row = SidebarRowID.workspace(home.id)
        switch dragged {
        case .pane: item = .pane(in: home.id, opensTabHere: opensTabHere)
        case .tab(let id): item = .tab(id, in: home.id)
        case .workspace(let pressed):
            row = pressed
            item = .workspace(home.id, isWorktree: WorkspaceOrder.staysInBlock(pressed, in: owner.workspaces))
        }
        let shown = owner.activeWorkspace
        return NavDropPlan(
            item: item, machine: home.machineID,
            bar: NavDropPlan.Bar(
                workspace: shown.id, shownTab: shown.activeID, machine: shown.machineID,
                frame: PaneGeometry.flipped(owner.tabBar, in: view),
                chips: owner.tabBar.chipFrames(in: view).map { NavDropPlan.Chip(id: $0.id, frame: $0.frame) }),
            sidebar: owner.sidebar.isShown ? PaneGeometry.flipped(owner.sidebar.view, in: view) : .zero,
            nav: owner.sidebar.isShown ? owner.sidebar.view.rowArea(in: view) : .zero, rows: rows(in: view),
            peers: WorkspaceOrder.peers(of: row, in: owner.workspaces),
            arrival: { [weak self] in self?.arrival(of: dragged, in: $0) ?? .isHere })
    }

    private func rows(in view: NSView) -> [NavDropPlan.Row] {
        var headed: WorkspaceController?
        return owner.sidebar.view.rowFrames(in: view).reversed().compactMap { id, frame in
            guard case .workspace(let id) = id, let workspace = owner.workspace(id: id) else {
                return headed.map {
                    NavDropPlan.Row(id: $0.id, machine: $0.machineID, frame: frame, isHeading: true)
                }
            }
            headed = workspace
            return NavDropPlan.Row(id: id, machine: workspace.machineID, frame: frame)
        }.reversed()
    }

    // Kept until another tab shows: a hidden tab is laid out to answer, and a drag asks at every move.
    private func arrival(of dragged: Dragged, in id: TabID) -> NavDropPlan.Arrival {
        if let known = arrivals[id] { return known }
        guard case .pane(let token) = dragged, let tab = owner.controller(id) else { return .isHere }
        let arrival: NavDropPlan.Arrival
        if holder(of: token) == id {
            let drawer = tab.drawerEdge(token: token)
            arrival = drawer.map { tab.layoutTakesDrawerPane($0) ? .takes : .full } ?? .isHere
        } else {
            owner.layOutUnmounted(tab)
            switch tab.arrivalRefusal {
            case nil: arrival = .takes
            case .focusMode?: arrival = .inFocusMode
            case .some: arrival = .full
            }
        }
        arrivals[id] = arrival
        return arrival
    }
}
