import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct ListPopoverTests {
    @Test func openWithoutAWindowDoesNothing() {
        let anchor = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 30))
        let popover = ListPopover(anchor: anchor)

        popover.open(rows: [ListPopover.Row(view: NSView(), height: 28)])

        #expect(!popover.isOpen)
    }
}
