import AppKit
import XCTest

@testable import TerminalKit

final class GhosttyLaidOutSizeTests: XCTestCase {
    private var window: NSWindow!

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
        window.close()
        window = nil
        super.tearDown()
    }

    private func started(_ surface: GhosttySurface) throws {
        surface.start(TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", "exec sleep 100"]))
        try XCTSkipIf(surface.surfacePtr == nil, "ghostty_surface_new failed")
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    }

    func test_aViewLaidOutAtTheBirthSize_reportsItsGrid() throws {
        let surface = GhosttySurface()
        let scale = window.backingScaleFactor
        surface.view.frame = NSRect(x: 0, y: 0, width: 800 / scale, height: 600 / scale)
        window.contentView?.addSubview(surface.view)
        defer {
            surface.view.removeFromSuperview()
            surface.terminate()
        }
        try started(surface)

        let size = try XCTUnwrap(surface.laidOutGridSize, "a view laid out at the birth size read as never laid out")
        XCTAssertGreaterThan(size.columns, 0)
    }

    func test_aViewNeverLaidOut_reportsNoGrid() throws {
        let surface = GhosttySurface()
        defer { surface.terminate() }
        try started(surface)

        XCTAssertNil(surface.laidOutGridSize, "a surface no window holds took its provisional grid for its size")
    }
}
