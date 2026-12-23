import TabKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
@Suite(.leakChecked)
struct MovePickerIconTests {
    @Test(arguments: [
        (PaneMove.Destination.drawer(.bottom, of: nil), DrawerEdge.bottom.symbol),
        (.drawer(.right, of: nil), DrawerEdge.right.symbol),
        (.scratch(of: nil), ToolFloat.scratch.icon),
        (.float(over: nil), PaneHeader.Control.floatSymbol),
    ])
    func aPlaceRowShowsItsOwnSymbolInThePaneTint(destination: PaneMove.Destination, symbol: String) throws {
        guard case .process(let chip, _) = MovePickerOverlay.leading(.pane(destination)) else {
            Issue.record("\(destination) leads with no chip")
            return
        }

        #expect(chip.look == ProcessIcon.pane.look)
        #expect(chip.mark == symbol)
        #expect(chip.image != nil)
    }
}
