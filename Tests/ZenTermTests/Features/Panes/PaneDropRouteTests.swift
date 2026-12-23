import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct PaneDropRouteTests {
    @Test func aTiledPaneIsPlaced() {
        #expect(PaneDropRoute(offline: false, isTiledHere: true) == .place)
    }

    @Test func aPaneFromADrawerOrAnotherTabMovesAsItsCommandDoes() {
        #expect(PaneDropRoute(offline: false, isTiledHere: false) == .move)
    }

    @Test func anOfflineMachinesWorkspaceRefusesBoth() {
        #expect(PaneDropRoute(offline: true, isTiledHere: true) == .refused)
        #expect(PaneDropRoute(offline: true, isTiledHere: false) == .refused)
    }
}
