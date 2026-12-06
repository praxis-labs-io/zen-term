import AppKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

// Scroll mode's motions, finds and selections over a grid built from text, with no shell and no window.
@MainActor
struct ScrollModeControllerTests {
    private final class ModeHost: NSView, TerminalModeHost {
        var state: ScrollCursorView.State?
        var readout: String?

        func setScrollCursor(
            _ state: ScrollCursorView.State?, readout: String?, metrics: @escaping () -> TerminalCellMetrics?
        ) {
            self.state = state
            self.readout = readout
        }

        func setFindFieldShown(_ shown: Bool) -> FindField? { nil }
    }

    private let mode = ScrollModeController()
    private let surface = RecordingSurface()
    private let host = ModeHost()

    private var grid: RecordingGrid { surface.recordingGrid }

    private func enter(_ rows: [String], on point: TerminalGridPoint? = nil) {
        surface.start(TerminalSurfaceConfig())
        surface.rows = rows
        mode.begin(surface: surface, panel: host)
        if let point { mode.land(on: point) }
    }

    private func press(_ key: TypedKey, sourceLocation: SourceLocation = #_sourceLocation) throws {
        #expect(mode.handle(try key.event()), "the mode took \(key)", sourceLocation: sourceLocation)
    }

    private func press(_ character: String, sourceLocation: SourceLocation = #_sourceLocation) throws {
        try press(.character(character), sourceLocation: sourceLocation)
    }

    private func type(_ keys: String) throws {
        for key in keys { try press(String(key)) }
    }

    // A full-width line rewraps onto two rows, so every row below it moves down one.
    private func rewrapPushingRowsDown(below row: Int) {
        surface.rows.insert("x", at: row)
        grid.droppedRows = -1
        mode.report(
            position: TerminalScrollPosition(total: surface.rows.count, offset: 0, viewport: 24, resized: true),
            from: surface)
    }

    @Test func hAtAnEmptyPromptStepsOntoThePrompt() throws {
        grid.cursorPoint = TerminalGridPoint(row: 0, column: 4)
        enter(["ab>"])
        #expect(mode.cursor?.column == 4, "precondition: on the shell cursor, past the written text")

        try press("h")

        #expect(mode.cursor == TerminalGridPoint(row: 0, column: 2))
    }

    @Test func backwardFindAtAnEmptyPromptReachesTheTextBeforeIt() throws {
        grid.cursorPoint = TerminalGridPoint(row: 0, column: 4)
        enter(["ab>"])

        try press(.chord("F", .shift, keyCode: 3))
        try press("a")

        #expect(mode.cursor == TerminalGridPoint(row: 0, column: 0))
    }

    @Test func theCursorStaysOnItsTextThroughARewrapThatRenumbersTheRows() {
        enter(["1", "2", "xxxx", "READ-HERE"], on: TerminalGridPoint(row: 3, column: 0))

        rewrapPushingRowsDown(below: 2)

        #expect(mode.cursor?.row == 4)
        #expect(surface.rows[4] == "READ-HERE")
    }

    @Test func aSelectionFollowsItsTextThroughARewrap_andYanksIt() throws {
        let board = NSPasteboard(name: NSPasteboard.Name("zenterm-scroll-mode-controller-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        defer { mode.end() }
        mode.yankPasteboard = board
        enter(["xxxx", "keep this text", "END"], on: TerminalGridPoint(row: 1, column: 0))
        try press("v")
        try press(.chord("$", .shift, keyCode: 21))
        #expect(grid.selectionBounds == TerminalGridPoint(row: 1, column: 0)...TerminalGridPoint(row: 1, column: 13))

        rewrapPushingRowsDown(below: 0)

        #expect(grid.selectionBounds == TerminalGridPoint(row: 2, column: 0)...TerminalGridPoint(row: 2, column: 13))
        try press("y")
        #expect(board.string(forType: .string) == "keep this text")
    }

    @Test func lStepsOverAWideCharacterInOne() throws {
        enter(["a漢b"], on: TerminalGridPoint(row: 0, column: 0))

        try press("l")
        #expect(mode.cursor?.column == 1)
        #expect(host.state?.cursor?.columns == 1...2, "drawn over both cells")
        #expect(host.state?.cursor?.glyph == "漢")
        try press("l")

        #expect(mode.cursor?.column == 3, "the b, past the wide character's second cell")
    }

    @Test func bracesStopAtMarkedPromptsRatherThanBlankLines() throws {
        grid.prompts = [0: .start, 4: .start]
        enter(["$ first", "out1", "", "out1b", "$ second", "out2"], on: TerminalGridPoint(row: 5, column: 0))

        try press(.chord("{", .shift, keyCode: 33))
        #expect(mode.cursor?.row == 4)
        try press(.chord("{", .shift, keyCode: 33))

        #expect(mode.cursor?.row == 0, "past the blank line inside the first command's output")
    }

    @Test func theModesOwnSelectionChangesKeepItUp() throws {
        var reports = 0
        grid.onSetSelection = { reports += 1 }
        enter(["hello there"], on: TerminalGridPoint(row: 0, column: 0))

        for key: TypedKey in [.character("v"), .character("w"), .escape, .character("v")] {
            try press(key)
            for _ in 0..<reports { mode.reportSelectionChange(from: surface) }
            reports = 0
        }

        #expect(mode.isActive, "every set and clear above reported back, and none was a click")
        #expect(grid.selectionBounds != nil)
    }

    @Test func vOnAnEmptyRowCountsTheCellUnderTheCursor() throws {
        enter(["above", "", "below"], on: TerminalGridPoint(row: 2, column: 0))
        try press("k")
        #expect(mode.cursor?.row == 1, "premise: on the empty row")

        try press("v")

        #expect(host.readout == "1 character")
    }

    @Test func vOverAWideCharacterPairCountsTwo() throws {
        enter(["中文", "end"], on: TerminalGridPoint(row: 0, column: 0))
        #expect(grid.row(0)?.cells.first?.width == 2, "premise: wide cells")

        try type("vl")

        #expect(host.readout == "2 characters")
    }
}
