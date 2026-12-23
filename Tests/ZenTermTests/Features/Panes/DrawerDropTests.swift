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

    private func shown(_ edge: DrawerEdge, swap: String?, openFrame: CGRect? = nil) -> PaneDropOverlay.Shown {
        DrawerDrop(edge: edge, swap: swap, openFrame: openFrame).shown(in: bounds)
    }

    @Test func aClosedDrawerShowsItsBar_emptyOrHoldingAPane() {
        #expect(shown(.bottom, swap: nil) == .preview(bottomBar, label: "Bottom Drawer"))
        #expect(shown(.bottom, swap: "Swaps With zsh") == .preview(bottomBar, label: "Swaps With zsh"))
        #expect(shown(.right, swap: nil) == .preview(rightBar, label: nil))
        #expect(shown(.right, swap: "Swaps With zsh") == .preview(rightBar, label: nil))
    }

    @Test(arguments: DrawerEdge.allCases)
    func anOpenDrawerShowsItsWholeFrame(edge: DrawerEdge) {
        let frame = CGRect(x: 400, y: 300, width: 400, height: 300)
        #expect(shown(edge, swap: "Swaps With zsh", openFrame: frame) == .preview(frame, label: "Swaps With zsh"))
    }
}
