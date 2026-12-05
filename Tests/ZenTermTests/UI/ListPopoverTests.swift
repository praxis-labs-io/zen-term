import AppKit
import XCTest

@testable import ZenTerm

final class ListPopoverTests: WindowTestCase {
    func test_openWithoutAWindowDoesNothing() {
        let anchor = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 30))
        let popover = ListPopover(anchor: anchor)

        popover.open(rows: [ListPopover.Row(view: NSView(), height: 28)])

        XCTAssertFalse(popover.isOpen)
    }
}
