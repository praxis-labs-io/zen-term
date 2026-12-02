import Foundation

// The accessibility value with its lines, visible range and selection, read at one moment and indexed once.
struct AccessibilityTextSnapshot {
    let value: String
    let length: Int
    let viewportTop: Int?
    let selection: ClosedRange<TerminalGridPoint>?
    let cursor: TerminalGridPoint?
    let visibleRange: NSRange
    let selectedRange: NSRange
    private let lineStarts: [Int]

    init(_ value: String, grid: TerminalGrid? = nil) {
        self.value = value
        var starts = [0]
        var offset = 0
        for unit in value.utf16 {
            offset += 1
            if unit == 0x0A { starts.append(offset) }
        }
        length = offset
        lineStarts = starts
        viewportTop = grid?.viewportTop
        selection = grid?.selectionBounds
        cursor = grid?.cursorPoint

        var visible = NSRange(location: 0, length: offset)
        var selected = NSRange(location: 0, length: 0)
        if let grid, let viewportTop, let end = Self.lastPoint(of: grid) {
            let top = TerminalGridPoint(row: viewportTop, column: 0)
            let bottom = TerminalGridPoint(row: viewportTop + grid.rowCount - grid.screenTop - 1, column: end.column)
            visible = Self.range(from: top, to: bottom, end: end, in: grid, length: offset) ?? visible
            if let selection {
                selected =
                    Self.range(from: selection.lowerBound, to: selection.upperBound, end: end, in: grid, length: offset)
                    ?? selected
            } else if let cursor, let tail = grid.text(from: cursor, to: end) {
                selected = NSRange(location: max(offset - tail.utf16.count, 0), length: 0)
            }
        }
        visibleRange = visible
        selectedRange = selected
    }

    func line(containing index: Int) -> Int {
        let clamped = min(max(index, 0), length)
        var low = 0
        var high = lineStarts.count
        while low < high {
            let mid = (low + high) / 2
            if lineStarts[mid] <= clamped { low = mid + 1 } else { high = mid }
        }
        return low - 1
    }

    func range(ofLine line: Int) -> NSRange? {
        guard lineStarts.indices.contains(line) else { return nil }
        let start = lineStarts[line]
        let end = line + 1 < lineStarts.count ? lineStarts[line + 1] : length
        return NSRange(location: start, length: end - start)
    }

    func isCurrent(for grid: TerminalGrid?) -> Bool {
        grid?.viewportTop == viewportTop && grid?.selectionBounds == selection && grid?.cursorPoint == cursor
    }

    private static func lastPoint(of grid: TerminalGrid) -> TerminalGridPoint? {
        guard let lastRow = grid.row(grid.rowCount - 1) else { return nil }
        return TerminalGridPoint(row: grid.rowCount - 1, column: max(lastRow.cells.count - 1, 0))
    }

    // A grid point has no offset in the value, so a range is placed by the length of the text after its start.
    private static func range(
        from start: TerminalGridPoint, to last: TerminalGridPoint, end: TerminalGridPoint, in grid: TerminalGrid,
        length: Int
    ) -> NSRange? {
        guard let tail = grid.text(from: start, to: end), let inside = grid.text(from: start, to: last) else {
            return nil
        }
        let location = max(length - tail.utf16.count, 0)
        return NSRange(location: location, length: min(inside.utf16.count, length - location))
    }
}
