import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct RowMenuPlacementTests {
    @Test(arguments: [
        (NSPoint(x: 400, y: 300), NSPoint(x: 400, y: 100)),
        (NSPoint(x: 700, y: 300), NSPoint(x: 500, y: 100)),
        (NSPoint(x: 400, y: 5), NSPoint(x: 400, y: 8)),
        (NSPoint(x: 400, y: 60), NSPoint(x: 400, y: 60)),
        (NSPoint(x: 1, y: 300), NSPoint(x: 8, y: 100)),
        (NSPoint(x: 400, y: 599), NSPoint(x: 400, y: 392)),
        (NSPoint(x: 799, y: 1), NSPoint(x: 592, y: 8)),
    ])
    func aMenuAtThePointer_staysInsideTheWindow(pointer: NSPoint, origin: NSPoint) {
        let card = NSSize(width: 200, height: 200)
        let container = NSSize(width: 800, height: 600)
        let placed = ListPopover.pointerOrigin(point: pointer, cardSize: card, containerSize: container)
        #expect(placed == origin)
        #expect(
            NSRect(origin: .zero, size: container).insetBy(dx: 8, dy: 8).contains(NSRect(origin: placed, size: card)))
    }

    @Test func aMenuAtThePointer_fitsItsWidestItem_betweenItsLimits() {
        #expect(ListPopover.pointerWidth(widestRow: 40) == 180)
        #expect(ListPopover.pointerWidth(widestRow: 200.4) == 213)
        #expect(ListPopover.pointerWidth(widestRow: 900) == 320)
    }
}
