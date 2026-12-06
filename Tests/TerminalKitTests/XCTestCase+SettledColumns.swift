import XCTest
import ZenTermTestSupport

@testable import TerminalKit

extension XCTestCase {
    // A surface is born at a default size and takes its view's size a main-queue turn after mounting, rewrapping the grid.
    func settledColumns(_ surface: GhosttySurface, _ grid: TerminalGrid, timeout: TimeInterval = 20) throws -> Int {
        let host = try XCTUnwrap(surface.view as? GhosttyHostView)
        let width = { grid.row(grid.viewportTop)?.cells.count }
        waitUntil(
            host.lastPushedFrameForTesting == host.bounds.size && width() == surface.cellMetrics?.columns,
            "the grid to take the view's width", timeout: timeout)
        return try XCTUnwrap(width())
    }
}
