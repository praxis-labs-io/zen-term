import AppKit
import PaneKit
import TabKit
import TerminalKit

struct PaneHandover {
    typealias Moved = TabController.Moved

    struct Arrival {
        let moved: Moved
        let tab: TabID
    }

    struct Handed {
        let tab: TabID
        let surfaces: [SurfaceID]
        var relabeled: [Arrival] = []
    }

    let tab: (TabID) -> TabController?
    let floats: ToolFloatController
    let floatSize: () -> NSSize
    let startShell: (SinglePaneContainer) -> Void
    let openTab: (Moved) -> TabID

    static func occupant(
        of container: SinglePaneContainer, tab: (TabID) -> TabController?, floats: ToolFloatController
    ) -> PaneHandle? {
        guard let edge = container.drawer else { return floats.scratch(in: container.tab) }
        return tab(container.tab)?.drawerHandle(edge)
    }

    func perform(
        _ plan: PaneMovePlan, moving pane: PaneHandle, transferring: Bool = false
    ) -> Result<Handed, PaneMove.Refusal> {
        guard let source = tab(plan.pane.tab) else { return .failure(.gone) }
        if let required = plan.place.requiredTab, tab(required) == nil { return .failure(.gone) }
        let container = plan.place.container
        if plan.startsShell, let container {
            startShell(container)
            guard occupant(of: container) != nil else { return .failure(.notStarted) }
        }
        if case .layout(plan.pane.tab, let slot) = plan.place {
            return moveToLayout(pane, in: source, plan.pane.tab, at: slot)
        }
        let displaced = container.flatMap(release)
        let left =
            plan.sourceTab == .takesNewShell
            ? source.releaseLastPane(pane.token) : lift(pane, from: plan.pane.tab, putting: displaced)
        guard let moved = left else {
            if let container, let displaced { put(displaced, in: container) }
            return .failure(.notStarted)
        }
        let landed = land(moved, at: plan.place, transferring: transferring)
        var handed = Handed(tab: landed, surfaces: [moved, displaced].compactMap { $0?.pane.surfaceID })
        if plan.changesLabels {
            handed.relabeled = [Arrival(moved: moved, tab: landed)]
            if let displaced { handed.relabeled.append(Arrival(moved: displaced, tab: plan.pane.tab)) }
        }
        return .success(handed)
    }

    func land(_ moved: Moved, at place: PaneMovePlan.Place, transferring: Bool = false) -> TabID {
        switch place {
        case .container(let container):
            put(moved, in: container, transferring: transferring)
            return container.tab
        case .float(let id):
            tab(id)?.receive(floats: [moved.pane] + moved.floats)
            moved.pane.content.view.setFrameSize(floatSize())
            return id
        case .layout(let id, let slot) where tab(id)?.receive(moved.pane, floats: moved.floats, at: slot) == true:
            return id
        case .layout, .newTab:
            return openTab(moved)
        }
    }

    func occupant(of container: SinglePaneContainer) -> PaneHandle? {
        Self.occupant(of: container, tab: tab, floats: floats)
    }

    private func release(_ container: SinglePaneContainer) -> Moved? {
        if let edge = container.drawer { return tab(container.tab)?.releaseOccupant(of: edge) }
        return releaseScratch(of: container.tab)
    }

    private func releaseScratch(of id: TabID) -> Moved? {
        guard let pane = floats.releaseScratch(in: id) else { return nil }
        return (pane, tab(id)?.releaseFloats(following: pane.token) ?? [])
    }

    private func put(_ moved: Moved, in container: SinglePaneContainer, transferring: Bool = false) {
        guard let holder = tab(container.tab) else { return }
        if let edge = container.drawer { return holder.receive(moved, in: edge, transferring: transferring) }
        floats.receiveScratch(moved.pane, in: container.tab, on: holder.machine(), size: floatSize())
        holder.receive(floats: moved.floats)
    }

    private func lift(_ pane: PaneHandle, from id: TabID, putting arriving: Moved?) -> Moved? {
        guard pane.location == .scratch else {
            let holder = tab(id)
            return arriving.map { holder?.exchange(pane: pane.token, for: $0) } ?? holder?.release(pane: pane.token)
        }
        let left = releaseScratch(of: id)
        if left != nil, let arriving { put(arriving, in: SinglePaneContainer(tab: id, drawer: nil)) }
        return left
    }

    // From a drawer or Scratch of the tab, whose floats stay with it.
    private func moveToLayout(
        _ pane: PaneHandle, in holder: TabController, _ id: TabID, at slot: PaneSlot
    ) -> Result<Handed, PaneMove.Refusal> {
        let surfaces = [pane.surfaceID].compactMap(\.self)
        guard pane.location == .scratch else {
            guard holder.moveToLayout(drawerPane: pane.token, at: slot) == nil else { return .failure(.noRoom) }
            return .success(Handed(tab: id, surfaces: surfaces))
        }
        holder.exitZoomIfNeeded(animated: false)
        guard holder.arrivalRefusal(at: slot) == nil, let left = floats.releaseScratch(in: id) else {
            return .failure(.noRoom)
        }
        guard holder.receive(left, floats: [], at: slot) else {
            put((left, []), in: SinglePaneContainer(tab: id, drawer: nil))
            return .failure(.noRoom)
        }
        return .success(Handed(tab: id, surfaces: surfaces, relabeled: [Arrival(moved: (left, []), tab: id)]))
    }
}
