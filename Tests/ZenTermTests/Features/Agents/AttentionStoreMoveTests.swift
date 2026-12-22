import Foundation
import TabKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct AttentionStoreMoveTests {
    @Test func aWaitingPaneIsStillWaitingAfterItMovesToAnotherTab_andItsOldTabIsNot() throws {
        let store = AttentionStore(now: { Date(timeIntervalSince1970: 0) })
        let (from, to) = (TabID(1), TabID(2))
        let pane = SurfaceIDs.mint()
        store.register(pane, tab: from)
        store.ask(pane, seen: false)
        let waiting = store.state(tab: from)
        try #require(waiting != SurfaceAttention.idle)

        store.move(pane, to: to)

        #expect(store.tab(of: pane) == to)
        #expect(store.agentWait(of: pane) == .ask)
        #expect(store.blockedCount == 1)
        #expect(store.state(tab: to) == waiting)
        #expect(store.state(tab: from) == SurfaceAttention.idle)
    }
}
