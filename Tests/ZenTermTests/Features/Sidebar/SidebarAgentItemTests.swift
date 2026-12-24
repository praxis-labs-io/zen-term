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

    @Test func nextWaiting_skipsAnOfflineAgentsLastState() {
        let items = [item(1, .blocked, offline: true), item(2, .blocked), item(3, .done, offline: true)]
        #expect(next(items) == SurfaceID(raw: 2))
        #expect(next(items, after: 2) == SurfaceID(raw: 2))
        #expect(next([items[0], items[2]]) == nil)
    }
}
