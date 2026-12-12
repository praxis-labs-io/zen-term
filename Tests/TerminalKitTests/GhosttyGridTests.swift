import AppKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

// A mark holds a libghostty pin, so one that outlives its surface reads freed memory.
@MainActor
@Suite(.serialized, .leakChecked)
final class GhosttyGridTests: SurfaceHostSuite {
    private func mounted(_ script: String) throws -> (GhosttySurface, TerminalGrid) {
        let surface = mount(GhosttySurface())
        surface.start(TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", script + "; sleep 100"]))
        try requireStarted(surface)
        let grid = surface.grid
        return (surface, try #require(grid))
    }

    private func text(of row: TerminalGridRow?) -> String? {
        row.map { $0.cells.map { $0.text.isEmpty && $0.width > 0 ? " " : $0.text }.joined() }?
            .trimmingCharacters(in: .whitespaces)
    }

    private func rowIndex(_ grid: TerminalGrid, _ text: String) -> Int? {
        (0..<grid.rowCount).last { self.text(of: grid.row($0)) == text }
    }

    private func awaitRow(
        _ grid: TerminalGrid, _ text: String, sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> Int {
        await waitUntil("\(text) on screen", timeout: .seconds(20), sourceLocation: sourceLocation) {
            self.rowIndex(grid, text) != nil
        }
        let row = rowIndex(grid, text)
        return try #require(row, "\(text) never printed", sourceLocation: sourceLocation)
    }

    private func selectedMark(_ surface: GhosttySurface, needle: String) async throws -> TerminalGridMark {
        let recorder = SelectionRecorder()
        surface.delegate = recorder
        defer { surface.delegate = nil }
        surface.search(needle)
        await waitUntil("the search to count its match", timeout: .seconds(10)) { recorder.searchTotal == 1 }
        surface.stepSearch(.next)
        await waitUntil("a selection", timeout: .seconds(5)) { recorder.searchStart != nil }
        return try #require(recorder.searchStart, "no selection arrived")
    }

    @Test func aMarkIsGoneOnceTheSurfaceIs() async throws {
        let (surface, grid) = try mounted("echo MARKHERE")
        let placed = grid.mark(TerminalGridPoint(row: try await awaitRow(grid, "MARKHERE"), column: 0))
        let mark = try #require(placed)

        surface.terminate(by: .agent)

        #expect(mark.place == .gone)
        let gridAfter = surface.grid
        #expect(gridAfter == nil)
    }

    @Test func aSelectedMarkIsGoneOnceTheSurfaceIs() async throws {
        let (surface, grid) = try mounted("echo 'xx NEEDLE'")
        _ = try await awaitRow(grid, "xx NEEDLE")
        let mark = try await selectedMark(surface, needle: "NEEDLE")

        surface.terminate(by: .agent)

        #expect(mark.place == .gone)
    }

    @Test func aSurfaceReleasedWithoutTerminatingLeavesItsMarksGone() async throws {
        var surface: GhosttySurface? = GhosttySurface()
        surface?.start(TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", "echo HERE; sleep 100"]))
        let started = surface?.isStarted == true
        try #require(started, "ghostty_surface_new failed")
        surface?.view.frame = Self.surfaceFrame
        let view = surface?.view
        window.contentView?.addSubview(try #require(view))
        let surfaceGrid = surface?.grid
        let grid = try #require(surfaceGrid)
        let placed = grid.mark(TerminalGridPoint(row: try await awaitRow(grid, "HERE"), column: 0))
        let mark = try #require(placed)
        weak let released = surface

        surface?.view.removeFromSuperview()
        surface = nil

        let outlived = released != nil
        #expect(!outlived, "the test kept the surface alive, so deinit never ran")
        #expect(mark.place == .gone)
    }

    @Test func aSurfaceNeverAskedForItsGridReleasesWithoutTerminating() throws {
        var surface: GhosttySurface? = GhosttySurface()
        surface?.start(TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", "sleep 100"]))
        let started = surface?.isStarted == true
        try #require(started, "ghostty_surface_new failed")
        weak let released = surface

        surface = nil

        let outlived = released != nil
        #expect(!outlived)
    }
}

private final class SelectionRecorder: TerminalSurfaceDelegate {
    var searchTotal: Int?
    var searchStart: TerminalGridMark?
    func surface(_ s: TerminalSurface, searchTotalDidChange total: Int?) { searchTotal = total }
    func surface(_ s: TerminalSurface, searchSelectionDidChange index: Int?, start: TerminalGridMark?) {
        searchStart = start
    }
}
