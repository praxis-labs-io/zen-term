import AppKit
import TabKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
final class TabChipPressTests {
    private var seen: [String] = []
    private lazy var chip: TerminalTabChip = {
        let chip = TerminalTabChip(
            id: TabID(1), index: 1, onClick: { [weak self] in self?.seen.append("select") }, onClose: {},
            onDoubleClick: { [weak self] in self?.seen.append("rename") }, directory: { nil })
        chip.frame = NSRect(x: 0, y: 0, width: 100, height: 28)
        chip.onDrag = { [weak self] phase, _ in self?.seen.append("\(phase)") }
        return chip
    }()

    private func event(_ type: NSEvent.EventType, _ x: CGFloat, clicks: Int = 1) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: type, location: NSPoint(x: x, y: 10), modifierFlags: [], timestamp: 0, windowNumber: 0,
                context: nil, eventNumber: 0, clickCount: clicks, pressure: 1))
    }

    // As the app delivers it: the drag sees each event first, and the chip gets what the drag leaves.
    private func send(_ type: NSEvent.EventType, _ x: CGFloat, clicks: Int = 1) throws {
        let event = try event(type, x, clicks: clicks)
        guard let left = chip.dragHandle.follow(event) else { return }
        switch type {
        case .leftMouseDown: chip.mouseDown(with: left)
        case .leftMouseUp: chip.mouseUp(with: left)
        default: break
        }
    }

    private func releases(
        _ press: TabChipPress, secondOfPair: Bool = false, drags: Bool = false, inside: Bool = true
    ) -> [Bool] {
        var press = press
        press.begin(isSecondOfPair: secondOfPair)
        if drags { press.becameDrag() }
        return [press.end(inside: inside), press.end(inside: inside)]
    }

    @Test func aPressSelectsOnItsOwnReleaseInside_andOnNoLaterOne() {
        #expect(releases(TabChipPress()) == [true, false])
        #expect(releases(TabChipPress(), inside: false) == [false, false])
    }

    @Test func aPressThatBecameADragOrRenames_selectsNothing() {
        #expect(releases(TabChipPress(), drags: true) == [false, false])
        #expect(releases(TabChipPress(), secondOfPair: true) == [false, false])
    }

    @Test func aChipSelectsOnTheRelease_notThePress() throws {
        try send(.leftMouseDown, 50)
        #expect(seen.isEmpty)
        try send(.leftMouseUp, 50)
        #expect(seen == ["select"])
    }

    @Test func aDraggedChipNeverSelects() throws {
        try send(.leftMouseDown, 50)
        try send(.leftMouseDragged, 90)
        try send(.leftMouseUp, 90)
        #expect(seen == ["began", "moved", "ended"])
    }

    @Test func aDragGoesOnAfterItsChipIsReleased() throws {
        weak var released: TerminalTabChip?
        let press = try event(.leftMouseDown, 50)
        let handle = autoreleasepool {
            let chip = TerminalTabChip(
                id: TabID(2), index: 2, onClick: {}, onClose: {}, onDoubleClick: {}, directory: { nil })
            chip.onDrag = { [weak self] phase, _ in self?.seen.append("\(phase)") }
            chip.dragHandle.press(press, in: nil)
            released = chip
            return chip.dragHandle
        }
        #expect(released == nil)
        _ = handle.follow(try event(.leftMouseDragged, 90))
        _ = handle.follow(try event(.leftMouseUp, 90))
        #expect(seen == ["began", "moved", "ended"])
    }

    @Test func aDoubleClickSelectsOnce_thenRenames() throws {
        for clicks in [1, 2] {
            try send(.leftMouseDown, 50, clicks: clicks)
            try send(.leftMouseUp, 50, clicks: clicks)
        }
        #expect(seen == ["select", "rename"])
    }
}
