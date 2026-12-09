import AppKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit
@testable import ZenTerm

// `zen pane read` reads the viewport from the grid, and has to match libghostty's own row reads.
@MainActor
@Suite(.serialized, .leakChecked)
final class PaneReadViewportTests: SurfaceHostSuite {
    private func rowByRow(_ surface: TerminalSurface) -> String? {
        guard let rows = surface.cellMetrics?.rows else { return nil }
        var lines = (0..<rows).map { surface.text(viewportRow: $0) ?? "" }
        while let last = lines.last, last.allSatisfy(\.isWhitespace) { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    @Test func theViewportReadsAsTodaysRowByRowRead_withWrappedLinesOnScreen() async throws {
        let script =
            #"seq 300; printf 'W%0300d\n  indented  \na\tb\na\346\274\242b   \n\n'; printf 'E%0150d\n' 0; echo END"#
        let surface = mount(GhosttySurface())
        surface.start(TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", script + "; sleep 100"]))
        try requireStarted(surface)
        await waitUntil("the laid-out size to reach the terminal", timeout: .seconds(5)) {
            guard let metrics = surface.cellMetrics, let laidOut = surface.laidOutGridSize else { return false }
            return laidOut.columns == metrics.columns && laidOut.rows == metrics.rows
        }
        await waitUntil("the script's last line", timeout: .seconds(10)) {
            self.rowByRow(surface)?.hasSuffix("END") == true
        }
        let surfaceGrid = surface.grid
        let grid = try #require(surfaceGrid)
        let top = grid.viewportTop
        let metricRows = surface.cellMetrics?.rows
        let rows = try #require(metricRows)
        let wrapsOnScreen = (top..<top + rows).contains { grid.row($0)?.wraps == true }
        try #require(wrapsOnScreen, "no wrapped line on screen")

        let viewportAtBottom = ControlResponder.viewport(of: surface)
        let atBottom = try #require(viewportAtBottom)
        #expect(atBottom == rowByRow(surface))

        surface.scroll(.lines(-(rows + 5)))
        await waitUntil("the viewport to scroll back", timeout: .seconds(5)) { grid.viewportTop < top }
        await waitUntil("the row-by-row read to settle on the scrolled viewport", timeout: .seconds(5)) {
            guard let scrolled = ControlResponder.viewport(of: surface) else { return false }
            return scrolled == self.rowByRow(surface)
        }
    }
}
