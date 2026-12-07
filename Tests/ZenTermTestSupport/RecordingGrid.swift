import TerminalKit

// `RecordingSurface`'s scrollback and rows as a grid, with a viewport and cursor a test can move and marks that follow dropped rows.
public final class RecordingGrid: TerminalGrid {
    private unowned let surface: RecordingSurface
    public private(set) var liveMarks = 0

    public var wrappingRows: Set<Int> = []
    public var prompts: [Int: TerminalGridRow.Prompt] = [:]
    public var onSetSelection: (() -> Void)?
    public var widthBeforeResize: Int?

    public init(surface: RecordingSurface) {
        self.surface = surface
    }

    private var lines: [String] { surface.scrollback + surface.rows }

    private var columns: Int { widthBeforeResize ?? surface.cellMetrics?.columns ?? 80 }

    private var movedViewportTop: Int?
    private var placedCursor: TerminalGridPoint?

    public var rowCount: Int { lines.count }

    public var viewportTop: Int {
        get { movedViewportTop ?? surface.scrollback.count }
        set { movedViewportTop = newValue }
    }

    public var cursorPoint: TerminalGridPoint? {
        get {
            if let placedCursor { return placedCursor }
            let written = lines.lastIndex { !$0.isEmpty }.map { $0 + 1 } ?? 0
            return TerminalGridPoint(row: min(written, max(rowCount - 1, 0)), column: 0)
        }
        set { placedCursor = newValue }
    }

    public var screenTop: Int { surface.scrollback.count }

    public var showsAlternateScreen = false

    public var primaryCursor: TerminalGridPoint?

    public var droppedRows = 0

    public private(set) var selectionBounds: ClosedRange<TerminalGridPoint>?

    public func row(_ index: Int) -> TerminalGridRow? {
        let lines = lines
        guard !surface.screenIsUnreadable, lines.indices.contains(index) else { return nil }
        var cells: [TerminalGridCell] = []
        for character in lines[index] {
            let width = RecordingSurface.width(character)
            cells.append(
                TerminalGridCell(
                    text: character == RecordingSurface.unwritten ? "" : String(character), width: width,
                    kind: .output))
            if width == 2 { cells.append(TerminalGridCell(text: "", width: 0, kind: .output)) }
        }
        cells += Array(
            repeating: TerminalGridCell(text: "", width: 1, kind: .output), count: max(columns - cells.count, 0))
        return TerminalGridRow(
            cells: cells, wraps: wrappingRows.contains(index), continues: wrappingRows.contains(index - 1),
            prompt: prompts[index] ?? .none)
    }

    public func text(from start: TerminalGridPoint, to end: TerminalGridPoint) -> String? {
        let first = min(start, end)
        let last = max(start, end)
        var text = ""
        guard first.column < columns, last.column < columns else { return nil }
        for index in first.row...last.row {
            guard let row = row(index) else { return nil }
            let from = index == first.row ? first.column : 0
            let through = min(index == last.row ? last.column : Int.max, row.cells.count - 1)
            let cells = from <= through ? Array(row.cells[from...through]) : []
            let written = cells.lastIndex { !$0.text.isEmpty }.map { cells[...$0] } ?? []
            text += written.filter { $0.width > 0 }.map { $0.text.isEmpty ? " " : $0.text }.joined()
            if index < last.row, !row.wraps { text += "\n" }
        }
        return text
    }

    public func mark(_ point: TerminalGridPoint) -> TerminalGridMark? {
        mark(point, onAlternate: showsAlternateScreen)
    }

    // A mark on the screen not showing reads as aside, as libghostty's does.
    private func mark(_ point: TerminalGridPoint, onAlternate: Bool) -> TerminalGridMark? {
        guard lines.indices.contains(point.row), point.column < columns else { return nil }
        liveMarks += 1
        let droppedAtMark = droppedRows
        return TerminalGridMark(
            read: { [weak self] in
                if let self, self.showsAlternateScreen != onAlternate { return .aside }
                let dropped = (self?.droppedRows ?? droppedAtMark) - droppedAtMark
                return .at(TerminalGridPoint(row: point.row - dropped, column: point.column))
            }, release: { [weak self] in self?.liveMarks -= 1 })
    }

    public func markPrimaryCursor() -> TerminalGridMark? { primaryCursor.flatMap { mark($0, onAlternate: false) } }

    public func setSelection(_ range: ClosedRange<TerminalGridPoint>?) {
        selectionBounds = range
        onSetSelection?()
    }
}
