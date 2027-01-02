import PaneKit
import TabKit

import struct ZenTermCore.CloseStakes
import enum ZenTermCore.LastPaneMove

struct PaneMovePlan: Equatable {
    struct Pane: Equatable {
        var token: Int
        var tab: TabID
        var location: PaneHandle.Location = .tree
        var isOnlyTiled = false
        var floats: [Int] = []
    }

    struct Workspace: Equatable {
        var id: WorkspaceID
        var machine: String?
        var offlineMachine: String?
    }

    // The window that holds the pane. A tab or workspace it does not hold is nil.
    struct Window {
        let workspaceHolding: (TabID) -> Workspace?
        let workspace: (WorkspaceID) -> Workspace?
        let holdsPane: (SinglePaneContainer) -> Bool
        let arrivalRefusal: (TabID, PaneSlot) -> PaneRearrangeRefusal?
        let closeStakes: (TabID, Set<Int>) -> CloseStakes?
        let shownScratch: TabID?
    }

    enum Place: Equatable {
        case layout(TabID, PaneSlot)
        case newTab
        case container(SinglePaneContainer)
        case float(over: TabID)

        var tab: TabID? {
            switch self {
            case .layout(let tab, _), .float(let tab): tab
            case .container(let container): container.tab
            case .newTab: nil
            }
        }

        var container: SinglePaneContainer? {
            guard case .container(let container) = self else { return nil }
            return container
        }

        var requiredTab: TabID? {
            switch self {
            case .container(let container): container.tab
            case .float(let tab): tab
            case .layout, .newTab: nil
            }
        }
    }

    enum SourceTab: Equatable { case stays, takesNewShell, closes }

    enum Focus: Equatable {
        case pane
        case stays
        case scratch(of: TabID)
    }

    let pane: Pane
    let place: Place
    let workspace: WorkspaceID
    // An empty container's own shell starts first, and the swap leaves it in the pane's place.
    let startsShell: Bool
    let sourceTab: SourceTab
    let focus: Focus

    // A terminal's labels name its tab, and whether it is in Scratch.
    var changesLabels: Bool {
        place.tab != pane.tab || place.container?.isScratch == true || pane.location == .scratch
    }

    var touchesScratch: Bool { pane.location == .scratch || place.container?.isScratch == true }

    func transfersAuxiliaryPane(in activeTab: TabID?) -> Bool {
        guard activeTab == pane.tab, place.tab == pane.tab else { return false }
        switch place {
        case .container: return pane.location != .float
        case .layout: return pane.location.drawer != nil || pane.location == .scratch
        case .float, .newTab: return false
        }
    }

    func showsTransferredFloat(in activeTab: TabID?) -> Bool {
        pane.location == .tree && place == .float(over: pane.tab) && activeTab == pane.tab && focus == .pane
    }

    static func decide(
        moving pane: Pane, to destination: PaneMove.Destination, at slot: PaneSlot, following: Bool, in window: Window
    ) -> Result<PaneMovePlan, PaneMove.Refusal> {
        guard let from = window.workspaceHolding(pane.tab) else { return .failure(.gone) }
        guard pane.location != .float else { return .failure(.float) }
        let place: Place
        switch destination {
        case .tab(let id): place = .layout(id, slot)
        case .newTab: place = .newTab
        case .drawer(let edge, let id): place = .container(SinglePaneContainer(tab: id ?? pane.tab, drawer: edge))
        case .scratch(let id): place = .container(SinglePaneContainer(tab: id ?? pane.tab, drawer: nil))
        case .float(let id):
            guard let id else { return .failure(.gone) }
            place = .float(over: id)
        }
        if let refusal = alreadyThere(pane, place) { return .failure(refusal) }
        let found: Workspace? =
            if case .newTab(let id) = destination {
                if let id { window.workspace(id) } else { from }
            } else {
                place.tab.flatMap { window.workspaceHolding($0) }
            }
        guard let to = found else { return .failure(.gone) }

        let lastPane = LastPaneMove.of(
            pane, toNewTabBeside: place == .newTab && to.id == from.id, staysInTab: place == .float(over: pane.tab),
            closeStakes: window.closeStakes)
        if lastPane == .refused { return .failure(.onlyPane) }
        guard to.machine == from.machine else {
            return .failure(.otherMachine(to.machine.map { MachineNames.name($0) }))
        }
        if let machine = from.offlineMachine { return .failure(.offline(machine)) }
        if let refusal = arrivalRefusal(of: pane, at: place, in: window) { return .failure(refusal) }

        let isSwap = place.container.map { window.holdsPane($0) } ?? false
        let startsShell = !isSwap && pane.isOnlyTiled && place.container?.tab == pane.tab
        let sourceTab: SourceTab =
            switch lastPane {
            case _ where isSwap || startsShell: .stays
            case .keepsTab: .takesNewShell
            case .closesTab: .closes
            case .refused, nil: .stays
            }
        return .success(
            PaneMovePlan(
                pane: pane, place: place, workspace: to.id, startsShell: startsShell, sourceTab: sourceTab,
                focus: focus(after: pane, place, following: following, shownScratch: window.shownScratch)))
    }

    private static func alreadyThere(_ pane: Pane, _ place: Place) -> PaneMove.Refusal? {
        guard place.tab == pane.tab else { return nil }
        switch (place, pane.location) {
        case (.layout, .tree): return .sameTab
        case (.container(let container), .drawer(let edge)) where container.drawer == edge: return .sameDrawer
        case (.container(let container), .scratch) where container.isScratch: return .sameScratch
        default: return nil
        }
    }

    // A drawer has no floor, and Scratch and a float are outside the layout. The pane's own tab measures as it moves.
    private static func arrivalRefusal(of pane: Pane, at place: Place, in window: Window) -> PaneMove.Refusal? {
        let arrival: (tab: TabID, slot: PaneSlot, needsRoom: Bool)
        switch place {
        case .layout(let tab, let slot): arrival = (tab, slot, true)
        case .container(let container) where !container.isScratch: arrival = (container.tab, .rootEnd, false)
        case .container, .float, .newTab: return nil
        }
        guard arrival.tab != pane.tab else { return nil }
        switch window.arrivalRefusal(arrival.tab, arrival.slot) {
        case .focusMode?: return .focusMode
        case .some: return arrival.needsRoom ? .noRoom : nil
        case nil: return nil
        }
    }

    private static func focus(
        after pane: Pane, _ place: Place, following: Bool, shownScratch: TabID?
    ) -> Focus {
        if following { return .pane }
        guard let shownScratch, [pane.tab, place.container?.tab].contains(shownScratch) else { return .stays }
        return .scratch(of: shownScratch)
    }
}
