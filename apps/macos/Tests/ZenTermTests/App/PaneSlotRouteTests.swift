import ControlProtocol
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct PaneSlotRouteTests {
    @Test func aTiledPaneIsPlacedInItsOwnTab_andAnyOtherArrivesByAMove() {
        #expect(PaneSlotRoute(isZoomed: false, location: .tree, staysInItsTab: true) == .place)
        #expect(PaneSlotRoute(isZoomed: false, location: .tree, staysInItsTab: false) == .move)
        #expect(PaneSlotRoute(isZoomed: false, location: .drawer(.bottom), staysInItsTab: true) == .move)
        #expect(PaneSlotRoute(isZoomed: false, location: .scratch, staysInItsTab: true) == .move)
    }

    @Test func focusModeRefusesEveryPaneButAFloat_whichTheMoveItselfRefuses() {
        #expect(PaneSlotRoute(isZoomed: true, location: .tree, staysInItsTab: true) == .focusMode)
        #expect(PaneSlotRoute(isZoomed: true, location: .drawer(.right), staysInItsTab: false) == .focusMode)
        #expect(PaneSlotRoute(isZoomed: true, location: .float, staysInItsTab: true) == .move)
    }

    @Test func aPaneIsPlacedOnlyAgainstATiledPaneOfItsWindow() {
        #expect(PaneSlotRoute.refusal(against: 6, location: .tree, sharesWindow: true) == nil)
        #expect(PaneSlotRoute.refusal(against: 6, location: .drawer(.bottom), sharesWindow: true)?.code == .badRequest)
        #expect(PaneSlotRoute.refusal(against: 6, location: .float, sharesWindow: true)?.code == .badRequest)
        #expect(PaneSlotRoute.refusal(against: 6, location: .tree, sharesWindow: false)?.code == .refused)
    }

    @Test func twoTiledPanesOfOneTabSwap() {
        #expect(PaneSlotRoute.refusal(swapping: 5, location: .tree, with: 6, sharesTab: true) == nil)
        #expect(PaneSlotRoute.refusal(swapping: 5, location: .tree, with: 6, sharesTab: false)?.code == .refused)
        #expect(
            PaneSlotRoute.refusal(swapping: 5, location: .drawer(.bottom), with: 6, sharesTab: true)?.code
                == .badRequest)
        #expect(PaneSlotRoute.refusal(swapping: 5, location: .scratch, with: 6, sharesTab: true)?.code == .badRequest)
    }

    @Test func panesThatAreNotNeighborsAreRefusedByName() {
        let refusal = PaneSlotRoute.notNeighbors(moving: 5, 6, 7)

        #expect(refusal.code == .refused)
        #expect(refusal.message.contains("Panes 6 and 7"))
    }
}
