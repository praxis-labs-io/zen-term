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

    private func mark(_ edge: DrawerEdge, swap: String?) -> PaneDropMark {
        DrawerDrop(edge: edge, swap: swap).mark(in: bounds)
    }

    @Test func anEmptyDrawerShowsItsBar_labeledWithItsNameOnBothEdges() {
        #expect(mark(.bottom, swap: nil) == PaneDropMark(shape: .bar(bottomBar, .bottom), label: "Bottom Drawer"))
        #expect(mark(.right, swap: nil) == PaneDropMark(shape: .bar(rightBar, .right), label: "Right Drawer"))
    }

    @Test func aDrawerThatHoldsAPaneShowsTheSameBar_namingThePaneItSwapsOut() {
        #expect(
            mark(.bottom, swap: "Swaps With zsh")
                == PaneDropMark(shape: .bar(bottomBar, .bottom), label: "Swaps With zsh"))
        #expect(
            mark(.right, swap: "Swaps With zsh")
                == PaneDropMark(shape: .bar(rightBar, .right), label: "Swaps With zsh"))
    }

    @Test func theBarIsThickerThanAnInsertionLine_soTheTwoNeverLookAlike() {
        #expect(DrawerDrop.barThickness > 2 * InsertionLine.thickness)
        #expect(bounds.contains(bottomBar) && bounds.contains(rightBar))
    }
}
