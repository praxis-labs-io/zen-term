import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct PaneDropRouteTests {
    @Test func aTiledPaneIsPlaced() {
        #expect(PaneDropRoute(offline: false, fromDrawer: false) == .place)
    }

    @Test func aDrawersPaneMovesAsItsCommandDoes() {
        #expect(PaneDropRoute(offline: false, fromDrawer: true) == .move)
    }

    @Test func anOfflineMachinesWorkspaceRefusesBoth() {
        #expect(PaneDropRoute(offline: true, fromDrawer: false) == .refused)
        #expect(PaneDropRoute(offline: true, fromDrawer: true) == .refused)
    }
}
