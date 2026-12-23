import CoreGraphics
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct DrawerDropTests {
    private let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
    private let bottomBar = CGRect(x: 0, y: 580, width: 800, height: 20)
    private let rightBar = CGRect(x: 780, y: 0, width: 20, height: 600)

    private func mark(_ edge: DrawerEdge, swaps: Bool) -> PaneDropMark {
        DrawerDrop(edge: edge, swaps: swaps).mark(in: bounds)
    }

    @Test func anEmptyDrawerShowsItsBar_labeledWithItsNameOnBothEdges() {
        #expect(mark(.bottom, swaps: false) == PaneDropMark(shape: .bar(bottomBar, .bottom), label: "Bottom Drawer"))
        #expect(mark(.right, swaps: false) == PaneDropMark(shape: .bar(rightBar, .right), label: "Right Drawer"))
    }

    @Test func aDrawerThatHoldsAPaneShowsTheSameBar_sayingItSwapsWithTheDrawer() {
        #expect(
            mark(.bottom, swaps: true)
                == PaneDropMark(shape: .bar(bottomBar, .bottom), label: "Swaps With Bottom Drawer"))
        #expect(
            mark(.right, swaps: true)
                == PaneDropMark(shape: .bar(rightBar, .right), label: "Swaps With Right Drawer"))
    }

    @Test func theBarIsThickerThanAnInsertionLine_soTheTwoNeverLookAlike() {
        #expect(DrawerDrop.barThickness > 2 * InsertionLine.thickness)
        #expect(bounds.contains(bottomBar) && bounds.contains(rightBar))
    }
}
