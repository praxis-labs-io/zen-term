import ControlProtocol
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct OutputWatchTests {
    private func surface(_ rows: [String]) -> RecordingSurface {
        let surface = RecordingSurface()
        surface.start(TerminalSurfaceConfig())
        surface.rows = rows
        return surface
    }

    @Test func textAlreadyOnScreenWhenTheWaitBeganIsNotAMatch() {
        let pane = surface(["server ready", "$ "])
        let watch = OutputWatch(needle: "ready", surface: pane)
        #expect(!watch.sawNeedle(in: pane))
        pane.rows = ["server ready", "$ ls"]
        #expect(!watch.sawNeedle(in: pane))
    }

    @Test func textPrintedAfterTheWaitBeganIsAMatch() {
        let pane = surface(["$ npm run dev"])
        let watch = OutputWatch(needle: "ready", surface: pane)
        pane.rows = ["$ npm run dev", "compiling"]
        #expect(!watch.sawNeedle(in: pane))
        pane.rows = ["$ npm run dev", "compiling", "server ready"]
        #expect(watch.sawNeedle(in: pane))
    }

    @Test func textThatScrollsMoreThanAScreenPastBetweenChecksIsAMatch() {
        let pane = surface(["$ run", "", ""])
        pane.cellMetrics = TerminalCellMetrics(columns: 80, rows: 3, cellWidth: 8, cellHeight: 16, gridInset: 2)
        let watch = OutputWatch(needle: "ready", surface: pane)

        pane.scrollback = ["$ run", "1", "2", "3", "server ready", "4", "5", "6"]
        pane.rows = ["7", "8", "9"]

        #expect(watch.sawNeedle(in: pane))
    }

    @Test func textAcrossASoftWrapIsAMatch() {
        let pane = surface(["$ run", ""])
        let watch = OutputWatch(needle: "server ready", surface: pane)

        pane.recordingGrid.wrappingRows = [1]
        pane.rows = ["$ run", "0000000server re", "ady"]

        #expect(watch.sawNeedle(in: pane))
    }

    @Test func textAPaneStartingAfterTheWaitBeganPrintsIsAMatch() {
        let pane = RecordingSurface()
        let watch = OutputWatch(needle: "ready", surface: pane)
        #expect(!watch.sawNeedle(in: pane))
        pane.start(TerminalSurfaceConfig())
        pane.rows = ["server ready", "$ "]
        #expect(watch.sawNeedle(in: pane))
    }

    @Test func textPrintedAfterAWaitThatBeganMidResizeIsAMatch() {
        let pane = surface(["$ npm run dev"])
        pane.recordingGrid.widthBeforeResize = 40
        let watch = OutputWatch(needle: "ready", surface: pane)
        pane.recordingGrid.widthBeforeResize = nil
        pane.rows = ["$ npm run dev", "server ready"]
        #expect(watch.sawNeedle(in: pane))
    }

    @Test func textAtTheScreensTopWhileAResizeHasNotReachedTheGridIsAMatch() {
        let pane = surface(["$ npm run dev", "", "", ""])
        pane.scrollback = ["earlier"]
        pane.cellMetrics = TerminalCellMetrics(columns: 80, rows: 2, cellWidth: 8, cellHeight: 16, gridInset: 2)
        let watch = OutputWatch(needle: "ready", surface: pane)
        pane.rows = ["$ npm run dev", "server ready", "", ""]
        #expect(watch.sawNeedle(in: pane))
    }

    @Test func theCursorLineGrowingIntoTheNeedleIsAMatch() {
        let pane = surface(["building... "])
        let watch = OutputWatch(needle: "done", surface: pane)
        pane.rows = ["building... done"]
        #expect(watch.sawNeedle(in: pane))
    }

    @Test func aRedrawnScreenOnlyMatchesWhenTheNeedleShowsUpMoreOften() {
        let pane = surface(["a", "b ready", "c"])
        let watch = OutputWatch(needle: "ready", surface: pane)
        pane.rows = ["x", "b ready", "y"]
        #expect(!watch.sawNeedle(in: pane))
        pane.rows = ["x", "b ready", "ready"]
        #expect(watch.sawNeedle(in: pane))
    }

    @Test func aFullScreenProgramDrawingTheNeedleAfterTheWaitBeganIsAMatch() {
        let pane = surface(["$ vim", ""])
        let watch = OutputWatch(needle: "ready", surface: pane)

        pane.recordingGrid.primaryCursor = TerminalGridPoint(row: 1, column: 0)
        pane.recordingGrid.showsAlternateScreen = true
        pane.rows = ["server ready", ""]

        #expect(watch.sawNeedle(in: pane))
    }

    @Test func aSecondFullScreenSessionDrawingTheNeedleIsAMatch_whenNoCheckSawTheFirst() {
        let pane = surface(["$ run", ""])
        pane.recordingGrid.primaryCursor = TerminalGridPoint(row: 1, column: 0)
        let watch = OutputWatch(needle: "ready", surface: pane)
        pane.recordingGrid.showsAlternateScreen = true
        pane.rows = ["server ready", ""]
        pane.recordingGrid.showsAlternateScreen = false
        pane.rows = ["$ run", ""]
        #expect(!watch.sawNeedle(in: pane), "premise: the first session drew the needle between checks")

        pane.recordingGrid.showsAlternateScreen = true
        pane.rows = ["server ready", ""]

        #expect(watch.sawNeedle(in: pane))
    }

    @Test func textPrintedAfterAFullScreenProgramTheWaitBeganUnderExitsIsAMatch() {
        let pane = surface(["old ready", "$ vim; echo ready", ""])
        pane.recordingGrid.primaryCursor = TerminalGridPoint(row: 2, column: 0)
        pane.recordingGrid.showsAlternateScreen = true
        pane.rows = ["vim", "", ""]
        let watch = OutputWatch(needle: "ready", surface: pane)
        pane.recordingGrid.showsAlternateScreen = false
        pane.rows = ["old ready", "$ vim; echo ready", "ready", "$ "]
        #expect(watch.sawNeedle(in: pane))
    }

    @Test func textAboveThePrimaryCursorWhenAFullScreenProgramExitsIsNotAMatch() {
        let pane = surface(["old ready", "$ vim; echo ready", ""])
        pane.recordingGrid.primaryCursor = TerminalGridPoint(row: 2, column: 0)
        pane.recordingGrid.showsAlternateScreen = true
        pane.rows = ["vim", "", ""]
        let watch = OutputWatch(needle: "ready", surface: pane)
        pane.recordingGrid.showsAlternateScreen = false
        pane.rows = ["old ready", "$ vim; echo ready", "$ "]
        #expect(!watch.sawNeedle(in: pane))
    }

    @Test func aNeedleWrappingOntoThePrimaryCursorsRowWhenAFullScreenProgramExitsIsAMatch() {
        let pane = surface(["$ run", "server ", "rea"])
        pane.recordingGrid.wrappingRows = [1]
        pane.recordingGrid.primaryCursor = TerminalGridPoint(row: 2, column: 3)
        pane.recordingGrid.showsAlternateScreen = true
        pane.rows = ["vim", "", ""]
        let watch = OutputWatch(needle: "server ready", surface: pane)
        pane.recordingGrid.showsAlternateScreen = false
        pane.rows = ["$ run", "server ", "ready"]
        #expect(watch.sawNeedle(in: pane))
    }

    @Test func textAPaneStartingUnderAFullScreenProgramPrintsBeforeItExitsIsAMatch() {
        let pane = RecordingSurface()
        let watch = OutputWatch(needle: "ready", surface: pane)
        pane.start(TerminalSurfaceConfig())
        pane.recordingGrid.primaryCursor = TerminalGridPoint(row: 1, column: 0)
        pane.recordingGrid.showsAlternateScreen = true
        pane.rows = ["vim", ""]
        #expect(!watch.sawNeedle(in: pane))
        pane.recordingGrid.showsAlternateScreen = false
        pane.rows = ["ready", "$ "]
        #expect(watch.sawNeedle(in: pane))
    }

    @Test func anAnsweredWaitFreesItsMark() async throws {
        let pane = surface(["$ npm run dev"])
        let listing = ListResult.Pane(
            token: 1, drawer: nil, title: "", cwd: nil, busy: false, agent: nil, name: nil, parent: nil,
            firstTask: nil)
        var answered = false
        let wait = try #require(
            PaneWait(
                PaneWait.Watched(
                    token: 1, surfaceID: SurfaceID(raw: 1), surface: pane, readsForeground: false, closesOnExit: false,
                    pane: { listing },
                    exit: { nil }, awaitsQueuedTask: { false }),
                caller: nil, output: "ready"
            ) { _ in answered = true })
        let clock = ManualClock()
        wait.start(timeout: nil, clock: clock)
        #expect(pane.recordingGrid.liveMarks == 1, "the wait holds a mark while it watches")

        pane.rows = ["$ npm run dev", "server ready"]
        clock.advance(by: PaneWait.checkInterval)
        #expect(answered, "the wait answers at its next check")

        #expect(pane.recordingGrid.liveMarks == 0)
        #expect(!wait.isWatching)
    }
}
