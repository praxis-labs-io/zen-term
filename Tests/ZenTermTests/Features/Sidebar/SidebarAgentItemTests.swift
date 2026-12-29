import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct SidebarAgentItemTests {
    private func item(_ raw: Int, _ state: AttentionTone, offline: Bool = false) -> SidebarAgentItem {
        var item = SidebarAgentItem(id: SurfaceID(raw: raw), state: state, summary: "", detail: "", message: nil)
        item.offlineState = offline ? .unreachable : nil
        return item
    }

    private func next(_ items: [SidebarAgentItem], after focused: Int? = nil) -> SurfaceID? {
        SidebarAgentItem.nextWaiting(in: items, after: focused.map { SurfaceID(raw: $0) })?.id
    }

    @Test func nextWaiting_stepsFromTheFocusedAgent_andWraps() {
        let items = [item(1, .blocked), item(2, .working), item(3, .done)]
        #expect(next(items) == SurfaceID(raw: 1))
        #expect(next(items, after: 1) == SurfaceID(raw: 3))
        #expect(next(items, after: 3) == SurfaceID(raw: 1))
    }

    @Test func nextWaiting_cyclesThroughAsksBeforeFinishedTurns() {
        let items = [item(1, .done), item(2, .blocked), item(3, .done), item(4, .blocked)]

        #expect(next(items) == SurfaceID(raw: 2))
        #expect(next(items, after: 2) == SurfaceID(raw: 4))
        #expect(next(items, after: 4) == SurfaceID(raw: 1))
        #expect(next(items, after: 1) == SurfaceID(raw: 3))
        #expect(next(items, after: 3) == SurfaceID(raw: 2))
    }

    @Test func nextWaiting_skipsAnOfflineAgentsLastState() {
        let items = [item(1, .blocked, offline: true), item(2, .blocked), item(3, .done, offline: true)]
        #expect(next(items) == SurfaceID(raw: 2))
        #expect(next(items, after: 2) == SurfaceID(raw: 2))
        #expect(next([items[0], items[2]]) == nil)
    }

    private func item(
        _ raw: Int, _ state: AttentionTone, in workspace: Int?, offline: Bool = false
    ) -> SidebarAgentItem {
        var item = item(raw, state, offline: offline)
        item.place.workspace = workspace.map(WorkspaceID.init(raw:))
        return item
    }

    @Test func waitingStates_showsBlockedOverDone_inEitherOrder() {
        let states = SidebarAgentItem.waitingStates(in: [
            item(1, .done, in: 1), item(2, .blocked, in: 1), item(3, .blocked, in: 2), item(4, .done, in: 2),
            item(5, .working, in: 3), item(6, .done, in: 3),
        ])
        #expect(
            states == [
                WorkspaceID(raw: 1): .blocked, WorkspaceID(raw: 2): .blocked, WorkspaceID(raw: 3): .done,
            ])
    }

    @Test func waitingStates_leavesOutRestingOfflineAndUnplacedAgents() {
        let states = SidebarAgentItem.waitingStates(in: [
            item(1, .working, in: 1), item(2, .idle, in: 2), item(3, .blocked, in: 3, offline: true),
            item(4, .done, in: nil),
        ])
        #expect(states.isEmpty)
    }
}
