import AppKit
import XCTest

@testable import TerminalKit

final class GhosttySurfaceLifecycleTests: XCTestCase {
    func test_startKeepsTheExistingBackend() {
        _ = NSApplication.shared
        var creations = 0
        let surface = GhosttySurface { _, _, _ in
            creations += 1
            return nil
        }
        surface.start(TerminalSurfaceConfig())
        XCTAssertEqual(creations, 1)

        let existing = UnsafeMutableRawPointer.allocate(byteCount: 1, alignment: 1)
        surface.surfacePtr = existing
        defer {
            surface.surfacePtr = nil
            existing.deallocate()
        }

        surface.start(TerminalSurfaceConfig())
        XCTAssertEqual(creations, 1)
        XCTAssertEqual(surface.surfacePtr, existing)
    }
}
