import CoreGraphics
import Testing
import ZenTermTestSupport

@testable import ZenTerm

// A window 800 by 600, measured from its top left, and a tooltip 120 by 24.
@Suite(.leakChecked)
@MainActor
struct DragTooltipTests {
    private let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
    private let size = CGSize(width: 120, height: 24)

    private func frame(_ x: CGFloat, _ y: CGFloat) -> CGRect {
        DragTooltip.frame(of: size, at: CGPoint(x: x, y: y), in: bounds)
    }

    @Test func theTooltipSitsCenteredBelowThePointer_clearOfIt() {
        let tooltip = frame(400, 300)
        #expect(tooltip.size == size)
        #expect(tooltip.midX == 400)
        #expect(tooltip.minY > 300)
    }

    @Test func theTooltipKeepsItsPlaceUnderThePointerAsItMoves() {
        let (first, second) = (frame(100, 100), frame(350, 420))
        #expect(second.minX - first.minX == 250)
        #expect(second.minY - first.minY == 320)
    }

    @Test(arguments: [10.0, 790.0])
    func atASideEdgeTheTooltipStaysWholeAndStillBelowThePointer(_ x: Double) {
        let tooltip = frame(x, 300)
        #expect(bounds.contains(tooltip))
        #expect(tooltip.minY == frame(400, 300).minY)
    }

    @Test func atTheBottomEdgeTheTooltipCrossesAboveThePointer() {
        let tooltip = frame(400, 595)
        #expect(tooltip.maxY < 595)
        #expect(bounds.contains(tooltip))
    }

    @Test(arguments: [(0.0, 0.0), (800.0, 0.0), (0.0, 600.0), (800.0, 600.0), (-40.0, -40.0)])
    func theTooltipStaysWholeInsideTheWindow_andNeverUnderThePointer(_ x: Double, _ y: Double) {
        let tooltip = frame(x, y)
        #expect(bounds.contains(tooltip))
        #expect(!tooltip.contains(CGPoint(x: x, y: y)))
    }

    @Test func aTerminalsDetailIsItsPath() {
        let content = PaneHeader.Content(process: .shell, name: "zsh", path: "~/Dev")
        #expect(DragTooltip.detail(of: content, after: "zsh") == "~/Dev")
        #expect(DragTooltip.detail(of: PaneHeader.Content(process: .shell, name: "zsh"), after: "zsh") == nil)
    }

    @Test func aPagesDetailLeavesOutTheNameItsTitleAlreadyShows() {
        let address = HeaderAddress(full: "/w/docs/a.md", folder: "docs/", name: "a.md")
        let content = PaneHeader.Content(process: .shell, name: "", address: address)
        #expect(DragTooltip.detail(of: content, after: "a.md") == "docs/")
        #expect(DragTooltip.detail(of: content, after: "Release Plan") == "docs/a.md")
    }
}
