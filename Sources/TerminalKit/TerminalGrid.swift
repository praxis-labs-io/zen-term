/// The screen and its scrollback as cells. Every read is of the screen showing now, and answers nil or `.gone`
/// once the surface is gone.
public protocol TerminalGrid: AnyObject {
    /// Rows in the scrollback and screen together.
    var rowCount: Int { get }
    /// The row at the top of the viewport.
    var viewportTop: Int { get }
    /// The first row of the screen showing, wherever the viewport is scrolled.
    var screenTop: Int { get }
    /// True while a full-screen program shows the alternate screen, which has no scrollback.
    var showsAlternateScreen: Bool { get }
    /// The terminal's width in cells. It trails `TerminalSurface.cellMetrics` until the backend applies a resize.
    var columns: Int { get }
    /// The screen's height in rows, trailing `cellMetrics` the same way.
    var screenRows: Int { get }
    /// The terminal's own cursor.
    var cursorPoint: TerminalGridPoint? { get }
    /// The selection, whoever made it, or nil. A block selection reports its corners.
    var selectionBounds: ClosedRange<TerminalGridPoint>? { get }

    func row(_ index: Int) -> TerminalGridRow?

    /// The text from one cell to another, both included, with soft-wrapped rows joined into one line.
    func text(from start: TerminalGridPoint, to end: TerminalGridPoint) -> String?

    /// Nil when `point` is outside the grid.
    func mark(_ point: TerminalGridPoint) -> TerminalGridMark?

    /// Marks the primary screen's cursor, where its output resumes once a full-screen program exits.
    func markPrimaryCursor() -> TerminalGridMark?

    /// Selects `range` as a drag would, without copying it. Nil clears the selection.
    func setSelection(_ range: ClosedRange<TerminalGridPoint>?)
}
