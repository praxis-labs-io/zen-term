import XCTest
import ZenTermTestSupport

@testable import TerminalKit

final class AccessibilityTextSnapshotTests: XCTestCase {
    func test_linesCountNewlinesBeforeTheIndex() {
        let snapshot = AccessibilityTextSnapshot("ab\ncd\n\nef")
        XCTAssertEqual((0...10).map(snapshot.line(containing:)), [0, 0, 0, 1, 1, 1, 2, 3, 3, 3, 3])
        XCTAssertEqual(snapshot.line(containing: -4), 0)
    }

    func test_lineRangesIncludeTheirNewline() {
        let snapshot = AccessibilityTextSnapshot("ab\ncd\n\nef")
        XCTAssertEqual(snapshot.range(ofLine: 0), NSRange(location: 0, length: 3))
        XCTAssertEqual(snapshot.range(ofLine: 2), NSRange(location: 6, length: 1))
        XCTAssertEqual(snapshot.range(ofLine: 3), NSRange(location: 7, length: 2))
        XCTAssertNil(snapshot.range(ofLine: 4))
        XCTAssertNil(snapshot.range(ofLine: -1))
    }

    func test_offsetsAreUTF16LikeTheAccessibilityAPI() {
        let value = "a😀b\nc"
        let snapshot = AccessibilityTextSnapshot(value)
        XCTAssertEqual(snapshot.length, (value as NSString).length)
        XCTAssertEqual(snapshot.range(ofLine: 1), NSRange(location: 5, length: 1))
        XCTAssertEqual(snapshot.line(containing: 5), 1)
    }

    func test_emptyTextHasOneEmptyLine() {
        let snapshot = AccessibilityTextSnapshot("")
        XCTAssertEqual(snapshot.line(containing: 0), 0)
        XCTAssertEqual(snapshot.range(ofLine: 0), NSRange(location: 0, length: 0))
    }

    func test_withoutAGridTheWholeValueIsVisibleAndNothingIsSelected() {
        let snapshot = AccessibilityTextSnapshot("ab\ncd")
        XCTAssertEqual(snapshot.visibleRange, NSRange(location: 0, length: 5))
        XCTAssertEqual(snapshot.selectedRange, NSRange(location: 0, length: 0))
    }

    func test_withoutASelectionTheSelectedRangeIsTheCursor() throws {
        let surface = RecordingSurface()
        surface.scrollback = ["zen-row-1"]
        surface.rows = ["zen-row-2", "zen-cursor-line", ""]
        let grid = surface.recordingGrid
        grid.cursorPoint = TerminalGridPoint(row: 2, column: 15)
        let value = try XCTUnwrap(Self.value(of: grid)) as NSString

        let snapshot = AccessibilityTextSnapshot(value as String, grid: grid)

        XCTAssertEqual(
            snapshot.selectedRange, NSRange(location: NSMaxRange(value.range(of: "zen-cursor-line")), length: 0))
    }

    func test_theVisibleRangeStartsMidLineWhenTheViewportTopContinuesAWrappedLine() throws {
        let surface = RecordingSurface()
        surface.scrollback = ["first", String(repeating: "a", count: 80), "bbb"]
        surface.rows = ["r0", "r1"]
        let grid = surface.recordingGrid
        grid.wrappingRows = [1]
        grid.viewportTop = 2
        let value = try XCTUnwrap(Self.value(of: grid)) as NSString

        let visible = AccessibilityTextSnapshot(value as String, grid: grid).visibleRange

        XCTAssertEqual(value.substring(with: visible), "bbb\nr0")
        XCTAssertEqual(value.substring(to: visible.location), "first\n" + String(repeating: "a", count: 80))
    }

    private static func value(of grid: TerminalGrid) -> String? {
        let last = grid.rowCount - 1
        let columns = grid.row(last)?.cells.count ?? 0
        return grid.text(
            from: TerminalGridPoint(row: 0, column: 0), to: TerminalGridPoint(row: last, column: columns - 1))
    }
}
