import AppKit
import XCTest
import ZenTermTestSupport

@testable import TerminalKit

final class GhosttyGridTests: XCTestCase {
    private var window: NSWindow!
    private var surfaces: [GhosttySurface] = []

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 800, height: 600),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
    }

    override func tearDown() {
        for surface in surfaces {
            surface.view.removeFromSuperview()
            surface.terminate()
        }
        surfaces = []
        window.close()
        window = nil
        super.tearDown()
    }

    private func mounted(_ script: String) throws -> (GhosttySurface, TerminalGrid) {
        let surface = GhosttySurface()
        surfaces.append(surface)
        surface.start(TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", script + "; sleep 100"]))
        try XCTSkipIf(surface.surfacePtr == nil, "ghostty_surface_new failed")
        surface.view.frame = NSRect(x: 0, y: 0, width: 780, height: 560)
        window.contentView?.addSubview(surface.view)
        return (surface, try XCTUnwrap(surface.grid))
    }

    private func text(of row: TerminalGridRow?) -> String? {
        row.map { $0.cells.map { $0.text.isEmpty && $0.width > 0 ? " " : $0.text }.joined() }?
            .trimmingCharacters(in: .whitespaces)
    }

    private func rowIndex(_ grid: TerminalGrid, _ text: String) -> Int? {
        (0..<grid.rowCount).last { self.text(of: grid.row($0)) == text }
    }

    private func awaitRow(
        _ grid: TerminalGrid, _ text: String, file: StaticString = #filePath, line: UInt = #line
    ) throws -> Int {
        waitUntil(rowIndex(grid, text) != nil, "\(text) on screen", timeout: 20, file: file, line: line)
        return try XCTUnwrap(rowIndex(grid, text), "\(text) never printed", file: file, line: line)
    }

    func test_aMarkStaysOnItsTextThroughOutputAndAResize() throws {
        let (surface, grid) = try mounted("printf 'MARKHERE %080d\\n' 0; sleep 1; seq 300")
        let line = "MARKHERE " + String(repeating: "0", count: 80)
        let row = try awaitRow(grid, line)
        let mark = try XCTUnwrap(grid.mark(TerminalGridPoint(row: row, column: 0)))
        _ = try awaitRow(grid, "300")

        guard case .at(let afterOutput) = mark.place else { return XCTFail("\(mark.place)") }
        XCTAssertEqual(text(of: grid.row(afterOutput.row)), line)

        let columns = surface.cellMetrics?.columns
        surface.view.frame = NSRect(x: 0, y: 0, width: 400, height: 560)
        waitUntil(self.surface(surface, rewrapped: columns), "the screen to rewrap", timeout: 20)
        guard case .at(let afterResize) = mark.place else { return XCTFail("\(mark.place)") }
        XCTAssertEqual(text(of: grid.row(afterResize.row))?.hasPrefix("MARKHERE"), true)
        XCTAssertEqual(grid.row(afterResize.row)?.wraps, true, "the line now wraps, so the resize moved text")
    }

    private func surface(_ surface: GhosttySurface, rewrapped columns: Int?) -> Bool {
        guard let grid = surface.grid, surface.cellMetrics?.columns != columns,
            let row = rowIndex(grid, "300")
        else { return false }
        return (0..<row).contains { grid.row($0)?.wraps == true }
    }

    func test_aMarkIsGoneOnceTheScrollbackDropsItsRow() throws {
        let (surface, grid) = try mounted("echo MARKHERE; sleep 1; seq 400000; echo DONE")
        let mark = try XCTUnwrap(grid.mark(TerminalGridPoint(row: try awaitRow(grid, "MARKHERE"), column: 0)))
        waitUntil(surface.activeScreenText?.contains("DONE") == true, "DONE on screen", timeout: 60)

        XCTAssertEqual(mark.place, .gone)
    }

    func test_aMarkIsGoneOnceTheSurfaceIs() throws {
        let (surface, grid) = try mounted("echo MARKHERE")
        let mark = try XCTUnwrap(grid.mark(TerminalGridPoint(row: try awaitRow(grid, "MARKHERE"), column: 0)))

        surface.terminate()

        XCTAssertEqual(mark.place, .gone)
        XCTAssertNil(surface.grid)
    }

    func test_aMarkIsAsideWhileTheAlternateScreenShows() throws {
        let (surface, grid) = try mounted(
            "echo MARKHERE; sleep 1; printf '\\033[?1049h'; sleep 1; printf '\\033[?1049l'")
        let row = try awaitRow(grid, "MARKHERE")
        _ = try settledColumns(surface, grid)
        let mark = try XCTUnwrap(grid.mark(TerminalGridPoint(row: row, column: 0)))

        waitUntil(mark.place == .aside, "the mark to go aside", timeout: 20)
        waitUntil(
            mark.place == .at(TerminalGridPoint(row: row, column: 0)), "the mark to come back to its row", timeout: 20)
    }

    func test_aWideCharacterIsOneCellFollowedByASpacer() throws {
        let (_, grid) = try mounted("printf 'a\\346\\274\\242b\\n'")
        let row = try XCTUnwrap(grid.row(try awaitRow(grid, "a漢b")))

        XCTAssertEqual(row.cells.prefix(4).map(\.text), ["a", "漢", "", "b"])
        XCTAssertEqual(row.cells.prefix(4).map(\.width), [1, 2, 0, 1])
    }

    func test_promptMarksReadAsPromptInputAndOutput() throws {
        let (_, grid) = try mounted(
            #"printf '\033]133;A\007PROMPT> \033]133;B\007echo hi\n\033]133;C\007OUT2\n'"#)
        let output = try XCTUnwrap(grid.row(try awaitRow(grid, "OUT2")))
        let prompt = try XCTUnwrap(grid.row(try awaitRow(grid, "PROMPT> echo hi")))

        XCTAssertEqual(prompt.prompt, .start)
        XCTAssertEqual(prompt.cells[0].kind, .prompt)
        XCTAssertEqual(prompt.cells[8].kind, .input)
        XCTAssertEqual(output.prompt, TerminalGridRow.Prompt.none)
        XCTAssertEqual(output.cells[0].kind, .output)
    }

    func test_aWrappedPromptKeepsOneStartOnItsFirstRow_throughAResizeEachWay() throws {
        let prompt = "PROMPT" + String(repeating: "-", count: 60) + "> "
        let (surface, grid) = try mounted(
            #"printf '\033]133;A\007\#(prompt)\033]133;B\007echo hi\n\033]133;C\007OUT2\n'"#)
        surface.view.frame = NSRect(x: 0, y: 0, width: 400, height: 560)
        _ = try awaitRow(grid, "OUT2")
        waitUntil(promptLine(grid).count == 2, "the prompt to wrap", timeout: 20)

        surface.view.frame = NSRect(x: 0, y: 0, width: 780, height: 560)
        waitUntil(promptLine(grid).count == 1, "the prompt to rejoin", timeout: 20)
        XCTAssertEqual(promptLine(grid).map(\.prompt), [.start], "widening moved the prompt's start")

        surface.view.frame = NSRect(x: 0, y: 0, width: 400, height: 560)
        waitUntil(promptLine(grid).count == 2, "the prompt to split", timeout: 20)
        XCTAssertEqual(promptLine(grid).map(\.prompt), [.start, .continuation], "narrowing moved the prompt's start")
    }

    private func promptLine(_ grid: TerminalGrid) -> [TerminalGridRow] {
        guard
            var index = (0..<grid.rowCount).first(where: { text(of: grid.row($0))?.hasPrefix("PROMPT") == true }),
            var row = grid.row(index)
        else { return [] }
        var rows = [row]
        while row.wraps, let next = grid.row(index + 1) {
            index += 1
            row = next
            rows.append(row)
        }
        return rows
    }

    func test_textReadsAcrossTheViewportsTopEdge() throws {
        let (surface, grid) = try mounted("seq 5000")
        let last = try awaitRow(grid, "5000")
        _ = try settledColumns(surface, grid)
        let top = grid.viewportTop

        let read = grid.text(
            from: TerminalGridPoint(row: top - 2, column: 0), to: TerminalGridPoint(row: top + 1, column: 9))

        let first = try XCTUnwrap(Int(text(of: grid.row(top - 2)) ?? ""))
        XCTAssertEqual(read, (first...first + 3).map(String.init).joined(separator: "\n"))
        XCTAssertEqual(grid.cursorPoint?.row, last + 1)
    }

    func test_aSetSelectionReadsBackCopiesAndClears() throws {
        let (surface, grid) = try mounted("seq 5000")
        let row = try awaitRow(grid, "10")
        let range = TerminalGridPoint(row: row, column: 0)...TerminalGridPoint(row: row + 1, column: 1)

        grid.setSelection(range)
        XCTAssertEqual(grid.selectionBounds, range)
        XCTAssertEqual(surface.copySelection(), "10\n11")

        grid.setSelection(nil)
        XCTAssertNil(grid.selectionBounds)
        XCTAssertNil(surface.copySelection())
    }

    func test_settingAndClearingTheSelectionTellsTheDelegate() throws {
        let (surface, grid) = try mounted("seq 50")
        let recorder = SelectionRecorder()
        surface.delegate = recorder
        let row = try awaitRow(grid, "10")

        grid.setSelection(TerminalGridPoint(row: row, column: 0)...TerminalGridPoint(row: row, column: 1))
        waitUntil(recorder.changes == 1, "the selection to change", timeout: 5)
        surface.clearScreen()
        waitUntil(recorder.changes == 2, "a screen clear to drop the selection", timeout: 5)
        XCTAssertNil(grid.selectionBounds)
    }

    func test_aFullResetDroppingTheSelectionTellsTheDelegate() throws {
        let (surface, grid) = try mounted("seq 50; sleep 2; printf '\\033c'; echo AFTER")
        let recorder = SelectionRecorder()
        surface.delegate = recorder
        let row = try awaitRow(grid, "10")

        grid.setSelection(TerminalGridPoint(row: row, column: 0)...TerminalGridPoint(row: row, column: 1))
        waitUntil(recorder.changes == 1, "the selection to change", timeout: 5)
        _ = try awaitRow(grid, "AFTER")

        XCTAssertNil(grid.selectionBounds)
        waitUntil(recorder.changes == 2, "a reset to drop the selection", timeout: 5)
    }

    func test_theScreensTopStaysPutWhileTheViewportScrollsBack() throws {
        let (surface, grid) = try mounted("seq 500")
        _ = try awaitRow(grid, "500")
        _ = try settledColumns(surface, grid)
        let top = grid.screenTop
        XCTAssertGreaterThan(top, 0)
        XCTAssertEqual(top, grid.viewportTop)

        surface.scroll(.top)

        waitUntil(grid.viewportTop == 0, "the viewport to scroll back", timeout: 5)
        XCTAssertEqual(grid.screenTop, top)
    }

    func test_aColumnPastTheRightEdgeIsOutsideTheGrid() throws {
        let (surface, grid) = try mounted("echo HERE")
        let row = try awaitRow(grid, "HERE")
        let columns = try settledColumns(surface, grid)
        let past = TerminalGridPoint(row: row, column: columns)

        XCTAssertNil(grid.mark(past))
        XCTAssertNil(grid.text(from: TerminalGridPoint(row: row, column: 0), to: past))
        XCTAssertNotNil(grid.mark(TerminalGridPoint(row: row, column: columns - 1)))
    }

    func test_aSurfaceReleasedWithoutTerminatingLeavesItsMarksGone() throws {
        var surface: GhosttySurface? = GhosttySurface()
        surface?.start(TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", "echo HERE; sleep 100"]))
        try XCTSkipIf(surface?.surfacePtr == nil, "ghostty_surface_new failed")
        surface?.view.frame = NSRect(x: 0, y: 0, width: 780, height: 560)
        window.contentView?.addSubview(try XCTUnwrap(surface?.view))
        let grid = try XCTUnwrap(surface?.grid)
        let mark = try XCTUnwrap(grid.mark(TerminalGridPoint(row: try awaitRow(grid, "HERE"), column: 0)))
        weak let released = surface

        surface?.view.removeFromSuperview()
        surface = nil

        XCTAssertNil(released, "the test kept the surface alive, so deinit never ran")
        XCTAssertEqual(mark.place, .gone)
    }

    func test_aSurfaceNeverAskedForItsGridReleasesWithoutTerminating() throws {
        var surface: GhosttySurface? = GhosttySurface()
        surface?.start(TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", "sleep 100"]))
        try XCTSkipIf(surface?.surfacePtr == nil, "ghostty_surface_new failed")
        weak let released = surface

        surface = nil

        XCTAssertNil(released)
    }

    func test_theSelectedSearchMatchCarriesAMarkOnItsStart() throws {
        let (surface, grid) = try mounted("seq 50; echo 'xx NEEDLE'")
        let row = try awaitRow(grid, "xx NEEDLE")

        let mark = try selectedMark(surface, needle: "NEEDLE", total: 1)

        XCTAssertEqual(mark.place, .at(TerminalGridPoint(row: row, column: 3)))
    }

    func test_theSelectedMarkStaysOnItsCopyWhileTheFullScrollbackDropsRows() throws {
        let (surface, grid) = try mounted(
            "seq 400000; for i in a b c d e f; do echo \"xx NEEDLE $i\"; done; read go; seq 3000; echo DONE")
        waitUntil(rowIndex(grid, "xx NEEDLE f") != nil, "the output to finish", timeout: 60)
        let mark = try selectedMark(surface, needle: "NEEDLE", total: 6)
        guard case .at(let before) = mark.place else { return XCTFail("the mark never landed") }
        let copy = try XCTUnwrap(text(of: grid.row(before.row)))

        surface.paste("go\r")
        waitUntil(surface.activeScreenText?.contains("DONE") == true, "DONE on screen", timeout: 30)

        guard case .at(let after) = mark.place else { return XCTFail("the mark's row was dropped") }
        XCTAssertLessThan(after.row, before.row, "premise: the scrollback dropped rows")
        XCTAssertEqual(text(of: grid.row(after.row)), copy)
        XCTAssertEqual(after.column, 3)
    }

    func test_aSelectedMarkIsGoneOnceTheSurfaceIs() throws {
        let (surface, grid) = try mounted("echo 'xx NEEDLE'")
        _ = try awaitRow(grid, "xx NEEDLE")
        var mark: TerminalGridMark? = try selectedMark(surface, needle: "NEEDLE", total: 1)

        surface.terminate()

        XCTAssertEqual(mark?.place, .gone)
        mark = nil
    }

    func test_aSurfaceReleasedWithoutTerminatingLeavesItsSelectedMarkGone() throws {
        var surface: GhosttySurface? = GhosttySurface()
        surface?.start(TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", "echo 'xx NEEDLE'; sleep 100"]))
        try XCTSkipIf(surface?.surfacePtr == nil, "ghostty_surface_new failed")
        surface?.view.frame = NSRect(x: 0, y: 0, width: 780, height: 560)
        window.contentView?.addSubview(try XCTUnwrap(surface?.view))
        _ = try awaitRow(try XCTUnwrap(surface?.grid), "xx NEEDLE")
        let mark = try selectedMark(try XCTUnwrap(surface), needle: "NEEDLE", total: 1)
        weak let released = surface

        surface?.view.removeFromSuperview()
        surface = nil

        XCTAssertNil(released, "the test kept the surface alive, so deinit never ran")
        XCTAssertEqual(mark.place, .gone)
    }

    private func selectedMark(_ surface: GhosttySurface, needle: String, total: Int) throws -> TerminalGridMark {
        let recorder = SelectionRecorder()
        surface.delegate = recorder
        defer { surface.delegate = nil }
        surface.search(needle)
        waitUntil(recorder.searchTotal == total, "the search total to reach \(total)", timeout: 10)
        surface.stepSearch(.next)
        waitUntil(recorder.searchStart != nil, "a selection", timeout: 5)
        return try XCTUnwrap(recorder.searchStart, "no selection arrived")
    }
}

private final class SelectionRecorder: TerminalSurfaceDelegate {
    var changes = 0
    var searchTotal: Int?
    var searchStart: TerminalGridMark?
    func surfaceSelectionDidChange(_ s: TerminalSurface) { changes += 1 }
    func surface(_ s: TerminalSurface, searchTotalDidChange total: Int?) { searchTotal = total }
    func surface(_ s: TerminalSurface, searchSelectionDidChange index: Int?, start: TerminalGridMark?) {
        searchStart = start
    }
}
