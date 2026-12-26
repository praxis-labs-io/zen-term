import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct SecondaryClickTests {
    private func press(_ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags = [], clicks: Int = 1) throws
        -> NSEvent
    {
        try #require(
            NSEvent.mouseEvent(
                with: type, location: NSPoint(x: 30, y: 12), modifierFlags: flags, timestamp: 0, windowNumber: 0,
                context: nil, eventNumber: 0, clickCount: clicks, pressure: 1))
    }

    private func rightAndControlClick(_ control: ControlView) throws -> [NSPoint] {
        var points: [NSPoint] = []
        control.onSecondaryClick = { points.append($0) }
        control.rightMouseDown(with: try press(.rightMouseDown))
        for clicks in 1...2 {
            control.mouseDown(with: try press(.leftMouseDown, .control, clicks: clicks))
            control.mouseUp(with: try press(.leftMouseUp, .control, clicks: clicks))
        }
        return points
    }

    private let threeAtThePointer = Array(repeating: NSPoint(x: 30, y: 12), count: 3)

    @Test func aRow_opensItsMenu_andChoosesNothing() throws {
        var chosen = 0
        let row = ListRow(ListRow.Content(title: "Row")) { chosen += 1 }
        row.frame = NSRect(x: 0, y: 0, width: 200, height: 28)
        let points = try rightAndControlClick(row)
        #expect(points == threeAtThePointer)
        #expect(chosen == 0)
    }

    @Test func aRowWithNoMenu_takesAControlClickAsAClick() throws {
        var chosen = 0
        let row = ListRow(ListRow.Content(title: "Row")) { chosen += 1 }
        row.frame = NSRect(x: 0, y: 0, width: 200, height: 28)
        try sendClick(to: row, flags: .control)
        #expect(chosen == 1)
    }

    @Test(arguments: [false, true])
    func anIconButton_opensItsMenu_andDoesNotFire(firesOnRelease: Bool) throws {
        var fired = 0
        let button = IconButton(symbol: "plus", accessibilityLabel: "Add") { fired += 1 }
        button.firesOnRelease = firesOnRelease
        button.frame = NSRect(x: 0, y: 0, width: 60, height: 28)
        let points = try rightAndControlClick(button)
        #expect(points == threeAtThePointer)
        #expect(fired == 0)
    }

    @Test func aPagesAddressPill_opensTheHeadersMenu_andNoPicker() throws {
        let pill = PaneAddressField(text: NSTextField(labelWithString: "example.com"), font: ChromeType.font(.small))
        pill.isField = true
        var picked = 0
        pill.onOpenPicker = { picked += 1 }
        let points = try rightAndControlClick(pill)
        #expect(points == threeAtThePointer)
        #expect(picked == 0)
    }

    @Test func aHeader_opensItsMenu_andStartsNoDrag() throws {
        let header = PaneHeader(
            content: PaneHeader.Content(process: .shell, name: "zsh", path: nil), controls: [.close],
            onControl: { _ in })
        var dragged = 0
        header.onDrag = { _, _ in dragged += 1 }
        let points = try rightAndControlClick(header)
        #expect(points == threeAtThePointer)

        header.mouseDown(with: try press(.leftMouseDown, .control))
        let away = try #require(
            NSEvent.mouseEvent(
                with: .leftMouseDragged, location: NSPoint(x: 200, y: 90), modifierFlags: .control, timestamp: 0,
                windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        _ = header.dragHandle.follow(away)
        #expect(dragged == 0)
    }
}
