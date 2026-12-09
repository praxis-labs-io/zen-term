import AppKit
import XCTest

@testable import TerminalKit

// The window is the subject: the hit test through `window.contentView` is what says a cover took the pointer.
final class GhosttyMouseReportGateTests: XCTestCase {
    private static let canvas = NSRect(x: 0, y: 0, width: 400, height: 300)
    private static let overPane = NSPoint(x: 200, y: 150)

    func test_aCoverOverThePaneTakesThePointerFromMovesAndFromTheParkedPointer() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: Self.canvas, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let container = NSView(frame: Self.canvas)
        let view = GhosttyHostView(frame: Self.canvas)
        view.pressedMouseButtons = { 0 }
        container.addSubview(view)
        window.contentView = container

        view.mouseMoved(with: try move(to: Self.overPane, in: window))
        XCTAssertEqual(view.mousePosPushesForTesting, 1)
        XCTAssertEqual(view.lastPushedMousePosForTesting, CGPoint(x: 200, y: 150))

        let cover = NSView(frame: Self.canvas)
        container.addSubview(cover)
        view.mouseMoved(with: try move(to: NSPoint(x: 210, y: 150), in: window))
        XCTAssertEqual(view.mousePosPushesForTesting, 2, "the move under the cover retires the pointer")
        XCTAssertEqual(view.lastPushedMousePosForTesting, CGPoint(x: -1, y: -1))

        view.reportParkedPointer(at: Self.overPane)
        XCTAssertEqual(view.mousePosPushesForTesting, 2, "the parked pointer under the cover reports nothing")

        cover.removeFromSuperview()
        view.reportParkedPointer(at: Self.overPane)
        XCTAssertEqual(view.mousePosPushesForTesting, 3, "the parked pointer reports once the cover goes")
        XCTAssertEqual(view.lastPushedMousePosForTesting, CGPoint(x: 200, y: 150))
    }

    private func move(to point: NSPoint, in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .mouseMoved, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0,
                pressure: 0))
    }
}
