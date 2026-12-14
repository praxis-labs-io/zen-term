import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .scopedAppConfig)
@MainActor
final class HostWindowPaneFloorTests {
    private let window = HostWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800))
    private let panesNeed = NSSize(width: 900, height: 600)

    init() {
        window.paneFloorSize = { [panesNeed] _ in panesNeed }
    }

    isolated deinit {
        window.close()
    }

    @Test func aResizeDrag_stopsAtThePaneFloors_andGrowsFreely() {
        #expect(window.sizeKeepingPaneFloors(NSSize(width: 500, height: 300)) == panesNeed)
        let grown = NSSize(width: 1600, height: 1000)
        #expect(window.sizeKeepingPaneFloors(grown) == grown)
    }

    @Test func aResizeDrag_neverGrowsAWindowWhosePanesAreAlreadySqueezed() {
        window.setFrame(NSRect(x: 0, y: 0, width: 800, height: 500), display: false)

        #expect(window.sizeKeepingPaneFloors(NSSize(width: 700, height: 400)) == NSSize(width: 800, height: 500))
    }

    @Test func aRestoredFrame_growsToHoldThePaneFloors() {
        window.setFrameWithinLimits(NSRect(x: 0, y: 0, width: 500, height: 400), animate: false)

        #expect(window.frame.size == panesNeed)
    }
}
