import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct PaneDropRouteTests {
    @Test func aTiledPaneIsPlaced_onASwapTargetToo() {
        #expect(PaneDropRoute(offline: false, isTiledHere: true, tradesPlaces: false) == .place)
        #expect(PaneDropRoute(offline: false, isTiledHere: true, tradesPlaces: true) == .place)
    }

    @Test func aPaneFromADrawerOrAnotherTabMovesAsItsCommandDoes() {
        #expect(PaneDropRoute(offline: false, isTiledHere: false, tradesPlaces: false) == .move)
    }

    @Test func aDrawersPaneOnASwapTargetTradesPlacesWithTheTiledPane() {
        #expect(PaneDropRoute(offline: false, isTiledHere: false, tradesPlaces: true) == .exchange)
    }

    @Test func anOfflineMachinesWorkspaceRefusesEveryDrop() {
        for isTiledHere in [true, false] {
            for tradesPlaces in [true, false] {
                let route = PaneDropRoute(offline: true, isTiledHere: isTiledHere, tradesPlaces: tradesPlaces)
                #expect(route == .refused)
            }
        }
    }
}
