import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
final class WorkspaceTabChipPressTests {
    private let strip = WorkspaceTabStrip()
    private var seen: [String] = []

    init() {
        var form = WorkspaceForm(editing: nil)
        form.addTab()
        form.addTab()
        form.select(0)
        strip.render(form)
        for chip in strip.chips { chip.frame = NSRect(x: 0, y: 0, width: 100, height: 28) }
        strip.onSelect = { [weak self] in self?.seen.append("select \($0)") }
        strip.onMove = { [weak self] in self?.seen.append("move \($0) to \($1)") }
        strip.onRename = { [weak self] index, _ in self?.seen.append("rename \(index)") }
    }

    private func send(_ type: NSEvent.EventType, _ x: CGFloat, clicks: Int = 1, to index: Int = 1) throws {
        let chip = strip.chips[index]
        let event = try #require(
            NSEvent.mouseEvent(
                with: type, location: chip.convert(NSPoint(x: x, y: 10), to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1))
        switch type {
        case .leftMouseDown: chip.mouseDown(with: event)
        case .leftMouseUp: chip.mouseUp(with: event)
        default: chip.mouseDragged(with: event)
        }
    }

    @Test func aChipSelectsOnTheRelease_notThePress() throws {
        try send(.leftMouseDown, 50)
        #expect(seen.isEmpty)
        try send(.leftMouseUp, 50)
        #expect(seen == ["select 1"])
    }

    @Test func aDraggedChipMoves_andNeverSelects() throws {
        try send(.leftMouseDown, 50)
        try send(.leftMouseDragged, 900)
        try send(.leftMouseUp, 900)
        #expect(seen == ["move 1 to 2"])
    }

    @Test func aDragBackOntoItsOwnPlaceSelectsNothing() throws {
        try send(.leftMouseDown, 50)
        try send(.leftMouseDragged, 60)
        try send(.leftMouseUp, 50)
        #expect(seen.isEmpty)
    }

    @Test func aPressThatSelectsNothing_givesFocusBack_afterTheTabsMove() throws {
        strip.chips[1].onPressEndedUnselected = { [weak self] in self?.seen.append("give back") }
        try send(.leftMouseDown, 50)
        try send(.leftMouseDragged, 900)
        try send(.leftMouseUp, 900)
        try send(.leftMouseDown, 50)
        try send(.leftMouseUp, 900)
        #expect(seen == ["move 1 to 2", "give back", "give back"])
    }

    @Test func aClickAndADoubleClickKeepFocus() throws {
        strip.chips[1].onPressEndedUnselected = { [weak self] in self?.seen.append("give back") }
        for clicks in [1, 2] {
            try send(.leftMouseDown, 50, clicks: clicks)
            try send(.leftMouseUp, 50, clicks: clicks)
        }
        #expect(!seen.contains("give back"))
    }

    @Test func aDoubleClickSelects_thenRenames() throws {
        for clicks in [1, 2] {
            try send(.leftMouseDown, 50, clicks: clicks)
            if clicks == 1 { #expect(!strip.isRenaming) }
            try send(.leftMouseUp, 50, clicks: clicks)
        }
        #expect(strip.chips[1].isRenaming)
    }
}
