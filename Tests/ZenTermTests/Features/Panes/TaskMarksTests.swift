import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct TaskMarksTests {
    private let marks = TaskMarks()
    private let id = SurfaceID(raw: 1)

    private func pane(_ rows: [String]) -> RecordingSurface {
        let pane = RecordingSurface()
        pane.start(TerminalSurfaceConfig())
        pane.rows = rows
        return pane
    }

    @Test func aReadWhileAResizeHasNotReachedTheGridReadsTheTask() {
        let pane = pane(["$ earlier", "$ make"])
        marks.mark(id, at: pane)
        pane.rows = ["$ earlier", "$ make", "built"]
        pane.recordingGrid.widthBeforeResize = 40

        #expect(marks.read(since: id, in: pane) == .text("$ make\nbuilt", truncated: false))
    }

    @Test func aReadTakesTheTasksRowFromItsFirstColumn() {
        let pane = pane(["$ earlier", "ask: "])
        pane.recordingGrid.cursorPoint = TerminalGridPoint(row: 1, column: 5)
        marks.mark(id, at: pane)

        pane.rows = ["$ earlier", "ask: typed", "answer"]

        #expect(marks.read(since: id, in: pane) == .text("ask: typed\nanswer", truncated: false))
    }

    @Test func aReadOnTheAlternateScreenReadsThatScreen_andSaysItIsTruncated() {
        let pane = pane(["$ earlier", "$ vim"])
        marks.mark(id, at: pane)

        pane.recordingGrid.showsAlternateScreen = true
        pane.rows = ["full screen", ""]

        #expect(marks.read(since: id, in: pane) == .text("full screen", truncated: true))
    }
}
