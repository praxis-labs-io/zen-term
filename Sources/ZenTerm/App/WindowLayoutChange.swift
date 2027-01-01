import Foundation
import LayoutKit
import ServerKit
import TabKit
import TerminalKit

// One window's part of an incoming layout: `release`, then `place`, then `close`, each run on every window in turn.
@MainActor
final class WindowLayoutChange {
    let owner: WindowController
    private let layout: IncomingLayout
    private let relocation: LayoutRelocation
    private let transit = LayoutTransit()
    private let listed: [UUID: LayoutDocument.Workspace]
    private let open: [WorkspaceController]
    private let openTabs: [TabID]
    private let showing: WorkspaceController
    private let shownTab: TabID?
    private let tabShowingScratch: TabID?
    private var released: [(id: LayoutRelocation.Pane, pane: PaneInTransit)] = []
    private var movedTabs: Set<TabID> = []
    // What another window builds again: each pane's token by terminal address, and each Scratch by tab key.
    private(set) var tokensLetGo: [String: Int] = [:]
    private(set) var scratchesLetGo: [UUID: LiveTerminal] = [:]

    init(owner: WindowController, layout: IncomingLayout, relocation: LayoutRelocation) {
        self.owner = owner
        self.layout = layout
        self.relocation = relocation
        listed = Dictionary(layout.workspaces.map { ($0.key, $0) }) { first, _ in first }
        open = owner.workspaces.filter { $0.machineID == layout.machine && $0.isRecordedInLayout }
        openTabs = open.flatMap(\.tabIDs)
        showing = owner.activeWorkspace
        shownTab = owner.activeWorkspace.activeID
        tabShowingScratch = openTabs.first(where: owner.floats.showsScratch(in:))
    }

    func release() {
        for move in relocation.panes {
            guard let (id, tab, _) = tab(at: move.from), let token = token(of: move.pane, in: tab, id),
                let pane = owner.floats.scratch(in: id)?.token == token
                    ? owner.floats.releaseScratch(in: id) : tab.release(only: token)
            else { continue }
            pane.surfaceID.map(owner.floats.removePanePresentation)
            if move.crossesWindows {
                letGo(pane)
            } else {
                transit.hold(pane, as: move.pane)
                released.append((move.pane, pane))
            }
        }
        for move in relocation.tabs where move.crossesWindows {
            guard let tab = tab(at: move.tab) else { continue }
            letGo(tab.controller, tab: tab.id, in: tab.workspace.folder)
        }
    }

    func place(opening: [LayoutRestore.RestoredWorkspace], naming tokens: [String: Int]) {
        transit.tokenByAddress = tokens
        placeMovedTabs(opening: opening)
        for workspace in open {
            guard let layout = listed[workspace.key] else { continue }
            workspace.pinnedName = layout.pinnedName
            openNewTabs(of: layout, in: workspace)
        }
        for id in openTabs {
            guard let workspace = owner.workspace(of: id), let tab = workspace.controller(id),
                let stored = listed[workspace.key]?.tabs.first(where: { $0.key == tab.key })
            else { continue }
            tab.apply(
                stored, floatArea: owner.floatPaneSize, transit: transit, address: layout.address,
                detach: layout.detach,
                reattaching: { owner.controlCoordinator.reattaching($0, from: transit) },
                adopting: { owner.controlCoordinator.adopting($0, from: transit) })
            TabPlace.applyScratch(
                of: stored, to: id, in: owner, transit: transit, layout: layout, wasShown: tabShowingScratch == id)
        }
        settleReleased()
    }

    func close() {
        let plan = LayoutClosePlan(
            open: open.map { workspace in
                LayoutClosePlan.Workspace(
                    id: workspace.id, key: workspace.key,
                    tabs: workspace.tabIDs.map { LayoutClosePlan.Tab(id: $0, key: workspace.controller($0)?.key) },
                    activeTab: workspace.activeID)
            },
            listed: listed.mapValues { $0.tabs.map(\.key) },
            showingWorkspace: showing.id, shownTab: shownTab, movedTabs: movedTabs)
        let openByID = Dictionary(uniqueKeysWithValues: open.map { ($0.id, $0) })
        for action in plan.workspaces {
            guard let workspace = openByID[action.workspace] else { continue }
            for id in action.removeTabs {
                layout.detach((workspace.controller(id)?.allSurfaces ?? []) + owner.floats.surfaces(in: id))
                owner.removeTab(id, by: .agent)
            }
            if action.closesWorkspace { owner.closeWorkspace(workspace, by: .agent) }
            workspace.arrange(action.tabOrder)
        }
        if plan.showsActiveTab, owner.activeWorkspace === showing {
            owner.workspacesCoordinator.showActiveTab()
        }
        owner.workspacesCoordinator.arrange(
            WorkspaceOrder.arranging(owner.workspaces, by: layout.workspaces.map(\.key)))
        owner.refreshWorkspaceNames()
        owner.renderTabBar()
        guard !released.isEmpty else { return }
        owner.attentionCoordinator.renderAttention()
        owner.attentionCoordinator.renderAgents()
    }

    private func tab(
        at place: LayoutRelocation.Place
    ) -> (id: TabID, controller: TabController, workspace: WorkspaceController)? {
        guard let workspace = open.first(where: { $0.key == place.workspace }),
            let id = workspace.tabIDs.first(where: { workspace.controller($0)?.key == place.tab }),
            let controller = workspace.controller(id)
        else { return nil }
        return (id, controller, workspace)
    }

    private func token(of pane: LayoutRelocation.Pane, in tab: TabController, _ id: TabID) -> Int? {
        switch pane {
        case .terminal(let address):
            owner.controlCoordinator.panes(in: id, of: tab).first { $0.surface.flatMap(layout.address) == address }?
                .token
        case .page(let token, _):
            tab.holdsPageInLayout(token: token) || owner.floats.scratch(in: id)?.token == token ? token : nil
        }
    }

    private func placeMovedTabs(opening: [LayoutRestore.RestoredWorkspace]) {
        let coordinator = owner.workspacesCoordinator
        let moves = relocation.tabs.filter { !$0.crossesWindows }.compactMap { move in
            tab(at: move.tab).map { (id: $0.id, key: move.tab.tab, source: $0.workspace, to: move.to) }
        }
        movedTabs = Set(moves.map(\.id))
        if let shownTab, movedTabs.contains(shownTab) { coordinator.dismissOverShowingTab() }
        for move in moves {
            guard let target = open.first(where: { $0.key == move.to }) else { continue }
            coordinator.hand(move.id, from: move.source, to: target) { target.receive($0, as: move.id) }
        }
        for restored in opening {
            let arriving = moves.filter { $0.to == restored.layout.key }.map { ($0.key, $0.id) }
            _ = owner.controlCoordinator.restoreWorkspace(
                restored, receiving: Dictionary(arriving) { first, _ in first }, transit: transit, adopts: true)
        }
    }

    // Tabs that are gone keep their place until `close`, so closing one shows its neighbor.
    private func openNewTabs(of stored: LayoutDocument.Workspace, in workspace: WorkspaceController) {
        let restored = layout.gaining[workspace.key]
        let shown = workspace.tabIDs.compactMap { workspace.controller($0)?.key }
        for tab in stored.tabs where !shown.contains(tab.key) {
            let id = owner.mintTabID()
            workspace.append(id)
            let resolved = restored?.layout.tabs.first { $0.key == tab.key } ?? tab
            let recipe = MachineRecipes.recipe(of: tab, in: workspace, restored: restored)
            owner.controlCoordinator.restoreTab(
                resolved, as: id, in: workspace, config: recipe.config, recipeTab: recipe.tab, transit: transit,
                adopts: true)
        }
        var order = stored.tabs.map(\.key)
        let listed = Set(order)
        for (index, key) in shown.enumerated() where !listed.contains(key) {
            order.insert(key, at: min(index, order.count))
        }
        workspace.arrange(order)
    }

    // A pane no tab took ends here, detached first so its terminal keeps running.
    private func settleReleased() {
        for (id, pane) in released {
            if let left = transit.take(id) {
                end(left)
                continue
            }
            guard let tab = owner.pane(token: pane.token)?.tab ?? owner.page(token: pane.token)?.tab,
                let workspace = owner.workspace(of: tab), let controller = workspace.controller(tab)
            else { continue }
            owner.workspacesCoordinator.settle([pane], in: tab, of: workspace)
            owner.layOutUnmounted(controller)
        }
    }

    private func letGo(_ pane: PaneInTransit) {
        pane.content.terminal.flatMap(layout.address).map { tokensLetGo[$0] = pane.token }
        end(pane)
    }

    // Leaves the tab with nothing in it, for `close` to remove.
    private func letGo(_ tab: TabController, tab id: TabID, in folder: URL) {
        if id == shownTab { owner.workspacesCoordinator.dismissOverShowingTab() }
        for pane in owner.controlCoordinator.panes(in: id, of: tab) {
            pane.surface.flatMap(layout.address).map { tokensLetGo[$0] = pane.token }
        }
        scratchesLetGo[tab.key] = owner.floats.scratch(in: id).flatMap { pane in
            pane.surface.flatMap(layout.address).map { at in
                LiveTerminal(
                    address: at, cwd: (pane.cwd ?? folder).path,
                    labels: [ServerLabel.pane: String(pane.token)])
            }
        }
        layout.detach(tab.allSurfaces + owner.floats.surfaces(in: id))
        for surface in tab.surfaceIDs { owner.attentionCoordinator.dropAgent(surface) }
        tab.shutdown(by: .agent, keepingPageImages: true)
        owner.floats.shutdownScope(id, by: .agent, keepingPageImages: true)
    }

    private func end(_ pane: PaneInTransit) {
        pane.content.terminal.map { layout.detach([$0]) }
        pane.content.end(by: .agent)
        NavRegistry.shared.unregister(token: pane.token)
        pane.surfaceID.map { owner.attentionCoordinator.release([$0]) }
        for workspace in owner.workspaces { workspace.recipeReadEnded(panes: [pane.token]) }
        owner.controlCoordinator.paneTokensReleased([pane.token])
    }
}
