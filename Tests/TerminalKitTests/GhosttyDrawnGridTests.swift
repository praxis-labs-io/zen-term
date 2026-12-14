import AppKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

// libghostty's grid against the placement's arithmetic, in a real surface.
@MainActor
@Suite(.serialized, .leakChecked)
final class GhosttyDrawnGridTests: SurfaceHostSuite {
    private func started(_ script: String = "exec sleep 100") throws -> (GhosttySurface, TerminalGrid) {
        let surface = hold(GhosttySurface())
        surface.view.frame = Self.surfaceFrame
        surface.start(TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", script], backingScale: 2))
        try requireStarted(surface)
        let grid = surface.grid
        return (surface, try #require(grid))
    }

    private func size(_ grid: TerminalGrid) -> GridPlacement.Size? {
        (grid as? GhosttyGrid)?.size.map { GridPlacement.Size(columns: $0.columns, rows: $0.rows) }
    }

    @Test func thePanesOwnGridIsTheOnePlacementFits() async throws {
        let (surface, grid) = try started()
        let fitted = surface.hostView.placement.fitted

        await waitUntil("libghostty to take the pane's grid", timeout: .seconds(5)) { self.size(grid) == fitted }
        #expect(size(grid) == fitted)
    }

    @Test func aDrawnGridLargerOrSmallerThanThePaneIsTheGridLibghosttyTakes() async throws {
        let (surface, grid) = try started("seq 200; echo SCROLLBACK_READY; exec sleep 100")
        let fitted = surface.hostView.placement.fitted
        let hasFittedGridWithScrollback = {
            self.size(grid) == fitted && grid.screenTop > 0
                && surface.activeScreenText?.contains("SCROLLBACK_READY") == true
        }
        await waitUntil(
            "libghostty to take the pane's grid and fill scrollback", timeout: .seconds(5), hasFittedGridWithScrollback)
        guard hasFittedGridWithScrollback() else { return }

        for drawn in [
            GridPlacement.Size(columns: fitted.columns + 7, rows: fitted.rows + 5),
            GridPlacement.Size(columns: fitted.columns - 9, rows: fitted.rows - 4),
        ] {
            surface.hostView.drawnGrid = drawn
            await waitUntil("libghostty to take \(drawn)", timeout: .seconds(5)) { self.size(grid) == drawn }
            guard size(grid) == drawn else { return }
        }
        surface.hostView.drawnGrid = nil
        await waitUntil("libghostty to take the pane's grid back", timeout: .seconds(5)) { self.size(grid) == fitted }
    }

    @Test func aTallerGridKeepsItsCursorRowInsideThePane() async throws {
        let (surface, grid) = try started("read -r row; printf '\\033[%s;1H' \"$row\"; exec sleep 100")
        let fitted = surface.hostView.placement.fitted
        let drawn = GridPlacement.Size(columns: fitted.columns, rows: fitted.rows + 10)
        surface.hostView.drawnGrid = drawn
        await waitUntil("libghostty to take \(drawn)", timeout: .seconds(5)) { self.size(grid) == drawn }
        guard size(grid) == drawn else { return }

        surface.paste(String(drawn.rows))
        surface.submit()
        await waitUntil("the cursor to reach the last drawn row", timeout: .seconds(5)) {
            grid.cursorPoint?.row == grid.screenTop + drawn.rows - 1
        }

        let host = surface.hostView
        host.layoutCanvas()
        let cursorBottom = try #require(host.placement.cursorBottom)
        let rowBottom = host.canvas.frame.maxY - cursorBottom
        #expect(host.canvas.frame.maxY > host.bounds.height, "the grid never shifted up")
        #expect(rowBottom >= 0, "the cursor's row sits below the pane")
    }
}
