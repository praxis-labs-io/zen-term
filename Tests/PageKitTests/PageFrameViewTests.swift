import AppKit
import Testing
import ZenTermTestSupport

@testable import PageKit

@Suite(.leakChecked)
@MainActor
struct PageFrameViewTests {
    @Test(arguments: [
        (NSSize(width: 600, height: 500), 0.2),
        (NSSize(width: 900, height: 400), 0.2),
        (NSSize(width: 3000, height: 1000), 0.5),
        (NSSize(width: 3000, height: 2000), 1),
        (NSSize(width: 4000, height: 3000), 1),
        (NSSize(width: 0, height: 400), 1),
    ])
    func aViewportShrinksToThePanesTighterSide_andNeverGrows(pane: NSSize, scale: CGFloat) {
        #expect(PageFrameView.scale(fitting: NSSize(width: 3000, height: 2000), in: pane) == scale)
    }
}
