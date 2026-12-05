import AppKit
import PaneKit
import TerminalKit
import XCTest

@testable import ZenTerm

final class PaneChromeSurfaceTests: WindowTestCase {
    private var window: NSWindow!
    private var controller: PaneCanvasController!
    private var originalConfig: GeneralConfig!

    override func setUp() {
        super.setUp()
        originalConfig = GeneralConfig.current
        GeneralConfig.setCurrentForTesting(.builtIn)
        Motion.isReduceMotionEnabled = { true }
        controller = PaneCanvasController(makeSurface: { RecordingSurface() })
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            styleMask: [.borderless], backing: .buffered, defer: false)
        let canvas = controller.canvasView
        canvas.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        window.contentView?.addSubview(canvas)
        controller.start()
        canvas.layoutSubtreeIfNeeded()
    }

    override func tearDown() {
        controller.shutdown()
        controller = nil
        window = nil
        GeneralConfig.setCurrentForTesting(originalConfig)
        super.tearDown()
    }

    private func focusedHost() throws -> PanelHostView {
        let surface = try XCTUnwrap(controller.allSurfaces.first)
        return try XCTUnwrap(controller.hostsForTesting.values.first { surface.view.isDescendant(of: $0) })
    }

    func test_openingFind_leavesTheTerminalsFrameAlone() throws {
        let host = try focusedHost()
        let terminal = try XCTUnwrap(controller.allSurfaces.first).view
        host.layoutSubtreeIfNeeded()
        let before = terminal.frame

        _ = host.setFindFieldShown(true)
        host.layoutSubtreeIfNeeded()

        XCTAssertEqual(terminal.frame, before, "the field floats over the header, so the grid must not reflow")
    }

    func test_aPanesLinkState_reachesItsHeader() throws {
        let host = try focusedHost()
        let surface = try XCTUnwrap(controller.allSurfaces.first)

        surface.delegate?.surface(surface, linkStateDidChange: .direct)

        XCTAssertEqual(host.header?.nameForTesting, "Disconnected")
    }
}
