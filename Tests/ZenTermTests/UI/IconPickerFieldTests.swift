import AppKit
import XCTest

@testable import ZenTerm

final class IconPickerFieldTests: WindowTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        Motion.isReduceMotionEnabled = { true }
    }

    func test_removingHostFromWindow_closesOpenGrid() {
        let field = IconPickerField(selected: "hammer")
        field.translatesAutoresizingMaskIntoConstraints = true
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 400),
            styleMask: [.borderless], backing: .buffered, defer: false)
        let host = NSView(frame: window.contentView!.bounds)
        window.contentView?.addSubview(host)
        host.addSubview(field)
        field.frame = NSRect(x: 20, y: 300, width: 220, height: ChromeMetrics.Height.control)
        window.makeFirstResponder(field)
        field.openForTesting()
        XCTAssertTrue(field.isPopoverOpen)
        XCTAssertTrue(window.contentView!.subviews.contains { $0 is ShadowCardView })

        host.removeFromSuperview()

        XCTAssertFalse(field.isPopoverOpen, "grid closes when the field leaves the window")
        XCTAssertFalse(
            window.contentView!.subviews.contains { $0 is ShadowCardView },
            "no orphaned grid card left drawn on the content view")
    }

    func test_aThemeChangeWhileOpen_keepsTheHighlight() {
        let original = Theme.current
        defer { Theme.setCurrentForTesting(original) }
        let (field, _) = openedField(selected: IconCatalog.defaultSymbol)
        field.moveHighlightForTesting(3)
        let arrowedTo = field.highlightedSymbolForTesting

        Theme.setCurrentForTesting(AppTheme(terminal: Theme.builtIn.terminal, accent: .magenta))
        field.reapplyThemeTree()

        XCTAssertTrue(field.isPopoverOpen)
        XCTAssertEqual(field.highlightedSymbolForTesting, arrowedTo, "the rebuild must not undo the arrowing")
    }

    func test_arrowNav_neverLandsOnASectionHeading() {
        let (field, _) = openedField(selected: IconCatalog.defaultSymbol)
        XCTAssertEqual(
            field.cellCountForTesting, IconCatalog.all.count,
            "one cell per roster symbol — a heading must not have become one")

        for _ in 0..<IconCatalog.all.count + 4 {
            field.moveHighlightForTesting(1)
            let symbol = field.highlightedSymbolForTesting
            XCTAssertNotNil(symbol)
            XCTAssertTrue(
                IconCatalog.all.contains(symbol ?? ""),
                "highlight landed on \(symbol ?? "nil"), which is not a roster symbol")
        }
    }

    func test_movingDownFromTheLastSymbolRow_keepsTheColumnInTheBrands() {
        let columns = IconPickerField.columnsForTesting
        let column = 2
        let rows = (IconCatalog.symbols.count + columns - 1) / columns
        let index = (rows - 1) * columns + column
        XCTAssertLessThan(index, IconCatalog.symbols.count, "the last row must reach this column")
        let (field, _) = openedField(selected: IconCatalog.symbols[index])

        field.moveVerticallyForTesting(1)

        XCTAssertEqual(
            field.highlightedSymbolForTesting, IconCatalog.brands[column],
            "Down from column \(column) of the last symbol row should hold that column in the brands")
    }

    func test_withACustomSection_downLandsDirectlyBelow() {
        let (field, _) = openedField(selected: "heart.fill")
        XCTAssertEqual(field.highlightedSymbolForTesting, "heart.fill", "opens on the custom cell")

        field.moveVerticallyForTesting(1)

        XCTAssertEqual(
            field.highlightedSymbolForTesting, IconCatalog.symbols[0],
            "Down from the one-cell Current row must land on the first symbol, not skew across it")
    }

    func test_withACustomSection_upFromAWideRowLandsOnTheShortRowsOnlyCell() {
        let (field, _) = openedField(selected: "heart.fill")
        field.moveVerticallyForTesting(1)
        field.moveHighlightForTesting(5)
        XCTAssertEqual(field.highlightedSymbolForTesting, IconCatalog.symbols[5])

        field.moveVerticallyForTesting(-1)

        XCTAssertEqual(
            field.highlightedSymbolForTesting, "heart.fill",
            "Up onto a one-cell row must land on that cell, not fall off it")
    }

    func test_customSymbol_opensHighlighted() {
        let (field, _) = openedField(selected: "heart.fill")
        XCTAssertEqual(field.highlightedSymbolForTesting, "heart.fill")
    }

    func test_resizingTheWindow_closesTheGrid() {
        let (field, window) = openedField(selected: IconCatalog.defaultSymbol, windowHeight: 900)
        XCTAssertTrue(field.isPopoverOpen, "precondition: the grid is up before the resize")

        window.setFrame(NSRect(x: 0, y: 0, width: 520, height: 400), display: false)

        XCTAssertFalse(field.isPopoverOpen, "the grid must close rather than strand itself")
        XCTAssertFalse(
            window.contentView!.subviews.contains { $0 is ShadowCardView },
            "no card left drawn on the content view after the resize")
    }

    func test_afterAResizeCloses_theGrid_returnReopensIt() throws {
        let (field, window) = openedField(selected: IconCatalog.defaultSymbol, windowHeight: 900)
        window.setFrame(NSRect(x: 0, y: 0, width: 520, height: 400), display: false)
        XCTAssertFalse(field.isPopoverOpen, "precondition: the resize closed the grid")

        field.keyDown(with: try key(36))

        XCTAssertTrue(field.isPopoverOpen)
        XCTAssertEqual(field.cellCountForTesting, IconCatalog.all.count, "reopening rebuilds the cells")
    }

    func test_arrowsMoveTheHighlight_andReturnCommitsIt() throws {
        let (field, window) = openedField(selected: IconCatalog.symbols[0])
        var changed: [String] = []
        field.onChange = { changed.append($0) }

        field.keyDown(with: try arrowKey(124))
        field.keyDown(with: try arrowKey(125))
        XCTAssertEqual(field.highlightedSymbolForTesting, IconCatalog.symbols[1 + IconPickerField.columnsForTesting])
        field.keyDown(with: try key(36))

        XCTAssertEqual(changed, [IconCatalog.symbols[1 + IconPickerField.columnsForTesting]])
        XCTAssertEqual(field.selected, changed.first)
        XCTAssertFalse(field.isPopoverOpen)
        XCTAssertTrue(window.firstResponder === field, "commit hands focus back to the field")
    }

    func test_keypadEnterCommitsTheHighlight() throws {
        let (field, _) = openedField(selected: IconCatalog.symbols[0])
        field.keyDown(with: try arrowKey(124))

        field.keyDown(with: try key(76, flags: [.function, .numericPad]))

        XCTAssertEqual(field.selected, IconCatalog.symbols[1])
        XCTAssertFalse(field.isPopoverOpen)
    }

    func test_clickingACell_commitsItsSymbol() throws {
        let (field, window) = openedField(selected: IconCatalog.symbols[0])
        var changed: [String] = []
        field.onChange = { changed.append($0) }
        field.moveHighlightForTesting(2)
        let cell = try XCTUnwrap(field.highlightedCellForTesting)
        let point = cell.convert(NSPoint(x: cell.bounds.midX, y: cell.bounds.midY), to: nil)
        let down = try mouse(.leftMouseDown, at: point, in: window)
        let up = try mouse(.leftMouseUp, at: point, in: window)

        cell.mouseDown(with: down)
        cell.mouseUp(with: up)

        XCTAssertEqual(changed, [IconCatalog.symbols[2]])
        XCTAssertFalse(field.isPopoverOpen)
        XCTAssertTrue(window.firstResponder === field)
    }

    private func key(_ code: UInt16, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
    }

    private func arrowKey(_ code: UInt16) throws -> NSEvent {
        try key(code, flags: [.function, .numericPad])
    }

    private func mouse(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    private func openedField(
        selected: String, windowHeight: CGFloat = 400
    ) -> (IconPickerField, NSWindow) {
        let field = IconPickerField(selected: selected)
        field.translatesAutoresizingMaskIntoConstraints = true
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: windowHeight),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView?.addSubview(field)
        field.frame = NSRect(x: 20, y: windowHeight - 100, width: 220, height: ChromeMetrics.Height.control)
        window.makeFirstResponder(field)
        field.openForTesting()
        return (field, window)
    }
}
