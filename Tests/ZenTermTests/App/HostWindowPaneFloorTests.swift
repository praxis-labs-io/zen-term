import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct HostWindowPaneFloorTests {
    private let panesNeed = NSSize(width: 900, height: 600)
    private let current = NSSize(width: 1200, height: 800)

    @Test func aResizeDrag_stopsAtThePaneFloors_andGrowsFreely() {
        let shrunk = HostWindow.size(NSSize(width: 500, height: 300), keepingPaneFloors: panesNeed, from: current)
        #expect(shrunk == panesNeed)
        let grown = NSSize(width: 1600, height: 1000)
        #expect(HostWindow.size(grown, keepingPaneFloors: panesNeed, from: current) == grown)
    }

    @Test func aResizeDrag_neverGrowsAWindowWhosePanesAreAlreadySqueezed() {
        let squeezed = NSSize(width: 800, height: 500)

        #expect(
            HostWindow.size(NSSize(width: 700, height: 400), keepingPaneFloors: panesNeed, from: squeezed) == squeezed)
    }

    @Test func aResizeDrag_isFree_whileTheActiveTabIsNotLaidOut() {
        let proposed = NSSize(width: 300, height: 200)
        #expect(HostWindow.size(proposed, keepingPaneFloors: nil, from: current) == proposed)
    }
}
