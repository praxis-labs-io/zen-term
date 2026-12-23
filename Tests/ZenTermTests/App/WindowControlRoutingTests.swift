import AppKit
import PaneKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct WindowControlRoutingTests {
    @Test func floatHeaderMoveToLayoutActsOnlyWhileScratchShows() {
        #expect(
            WindowControlCoordinator.floatHeaderAction(for: .moveToLayout, showsScratch: true) == .moveScratchToLayout)
        #expect(WindowControlCoordinator.floatHeaderAction(for: .moveToLayout, showsScratch: false) == .ignore)
        #expect(WindowControlCoordinator.floatHeaderAction(for: .dock, showsScratch: false) == .dock)
        #expect(WindowControlCoordinator.floatHeaderAction(for: .close, showsScratch: true) == .close)
    }

    @Test func closingChildrenSkipsParentsStillLiveElsewhere_andKeepsOutlivingChildren() {
        let surface = RecordingSurface()
        defer { surface.terminate(by: .agent) }
        let liveParentChild = PaneHandle(
            token: 20, content: .terminal(surface), location: .tree, record: PaneRecord(parent: 10))
        let deadParentChild = PaneHandle(
            token: 21, content: .terminal(surface), location: .tree, record: PaneRecord(parent: 11))
        let outlivingChild = PaneHandle(
            token: 22, content: .terminal(surface), location: .tree,
            record: PaneRecord(parent: 11, outlivesParent: true))

        let closing = WindowControlCoordinator.closingChildTokens(
            of: [10, 11], isLive: { $0 == 10 }, panes: [liveParentChild, deadParentChild, outlivingChild])

        #expect(closing == [21])
    }
}
