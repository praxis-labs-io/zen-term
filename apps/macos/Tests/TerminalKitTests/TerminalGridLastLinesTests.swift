import Testing
import ZenTermTestSupport

@testable import TerminalKit

@Suite(.leakChecked)
@MainActor
struct TerminalGridLastLinesTests {
    @Test func theLastLinesReachIntoTheScrollbackAndDropTrailingBlanks() {
        let surface = RecordingSurface()
        surface.scrollback = (1...150).map(String.init)
        surface.rows = (151...160).map(String.init) + ["   ", "  ", ""]

        let tail = surface.recordingGrid.text(lastLines: 100)?.components(separatedBy: "\n")

        #expect(tail == (61...160).map(String.init))
    }

    @Test func aWrappedLineIsOneLine_andOnlyTheRowsReturnedAreRead() throws {
        let surface = RecordingSurface()
        var rows: [String] = []
        var wrapping: Set<Int> = []
        for line in 1...300 {
            if line.isMultiple(of: 7) {
                wrapping.insert(rows.count)
                rows += ["L\(line)-" + String(repeating: "0", count: 80 - "L\(line)-".count), "tail\(line)"]
            } else {
                rows.append(String(line))
            }
        }
        surface.scrollback = rows
        surface.rows = ["  ", ""]
        surface.recordingGrid.wrappingRows = wrapping
        let grid = RowCountingGrid(surface.recordingGrid)

        for count in [1, 6, 40] {
            grid.rowsRead = []
            let tail = grid.text(lastLines: count)
            let read = try #require(grid.textRead, "\(count) lines")

            #expect(tail == Self.wholeScreenTail(grid, count), "\(count) lines")
            #expect(tail?.components(separatedBy: "\n").count == count)
            #expect(grid.rowsRead.min() == read.lowerBound.row, "\(count) lines read a row above the first")
            #expect(
                grid.text(from: read.lowerBound, to: read.upperBound)?.components(separatedBy: "\n").count == count,
                "\(count) lines read more lines than they return")
        }
    }

    private static func wholeScreenTail(_ grid: TerminalGrid, _ count: Int) -> String? {
        let last = grid.rowCount - 1
        let columns = grid.row(last)?.cells.count ?? 0
        guard
            let screen = grid.text(
                from: TerminalGridPoint(row: 0, column: 0), to: TerminalGridPoint(row: last, column: columns - 1))
        else { return nil }
        var lines = screen.components(separatedBy: "\n")
        while let last = lines.last, last.allSatisfy(\.isWhitespace) { lines.removeLast() }
        return lines.suffix(count).joined(separator: "\n")
    }
}

private final class RowCountingGrid: TerminalGrid {
    private let grid: TerminalGrid
    var rowsRead: [Int] = []
    var textRead: ClosedRange<TerminalGridPoint>?

    init(_ grid: TerminalGrid) { self.grid = grid }

    var rowCount: Int { grid.rowCount }
    var viewportTop: Int { grid.viewportTop }
    var screenTop: Int { grid.screenTop }
    var showsAlternateScreen: Bool { grid.showsAlternateScreen }
    var cursorPoint: TerminalGridPoint? { grid.cursorPoint }
    var selectionBounds: ClosedRange<TerminalGridPoint>? { grid.selectionBounds }

    func row(_ index: Int) -> TerminalGridRow? {
        rowsRead.append(index)
        return grid.row(index)
    }

    func text(from start: TerminalGridPoint, to end: TerminalGridPoint) -> String? {
        textRead = start...end
        return grid.text(from: start, to: end)
    }

    func mark(_ point: TerminalGridPoint) -> TerminalGridMark? { grid.mark(point) }

    func markPrimaryCursor() -> TerminalGridMark? { grid.markPrimaryCursor() }

    func setSelection(_ range: ClosedRange<TerminalGridPoint>?) { grid.setSelection(range) }
}
