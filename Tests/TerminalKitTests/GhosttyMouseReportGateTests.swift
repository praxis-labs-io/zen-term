import AppKit
import XCTest

@testable import TerminalKit

// The window is the subject: the hit test through `window.contentView` is what says a cover took the pointer.
final class GhosttyMouseReportGateTests: XCTestCase {
    private static let canvas = NSRect(x: 0, y: 0, width: 400, height: 300)
    private static let overPane = NSPoint(x: 200, y: 150)
    private static let retired = CGPoint(x: -1, y: -1)

    func test_aCoverTakesThePointerAndAPressOrTheParkedPointerBringsItBack() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: Self.canvas, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let container = NSView(frame: Self.canvas)
        let view = GhosttyHostView(frame: Self.canvas)
        var buttonsDown = 0
        view.pressedMouseButtons = { buttonsDown }
        container.addSubview(view)
        window.contentView = container
        let cover = NSView(frame: Self.canvas)

        view.mouseMoved(with: try event(.mouseMoved, at: Self.overPane, in: window))
        XCTAssertEqual(view.mousePosPushesForTesting, 1)
        XCTAssertEqual(view.lastPushedMousePosForTesting, CGPoint(x: 200, y: 150))

        container.addSubview(cover)
        view.reportParkedPointer(at: Self.overPane)
        XCTAssertEqual(view.mousePosPushesForTesting, 2, "the parked pointer under a cover retires the held position")
        XCTAssertEqual(view.lastPushedMousePosForTesting, Self.retired)

        view.mouseMoved(with: try event(.mouseMoved, at: NSPoint(x: 210, y: 150), in: window))
        XCTAssertEqual(view.mousePosPushesForTesting, 2, "a move under the cover reports nothing")

        cover.removeFromSuperview()
        buttonsDown = 1
        view.mouseDown(with: try event(.leftMouseDown, at: NSPoint(x: 210, y: 150), in: window))
        XCTAssertEqual(view.mousePosPushesForTesting, 3, "the first press after the cover goes recovers the pointer")
        XCTAssertEqual(view.lastPushedMousePosForTesting, CGPoint(x: 210, y: 150))

        buttonsDown = 0
        view.mouseUp(with: try event(.leftMouseUp, at: NSPoint(x: 210, y: 150), in: window))
        container.addSubview(cover)
        view.mouseMoved(with: try event(.mouseMoved, at: NSPoint(x: 220, y: 150), in: window))
        XCTAssertEqual(view.mousePosPushesForTesting, 4, "the move under the cover retires the pointer")
        XCTAssertEqual(view.lastPushedMousePosForTesting, Self.retired)

        cover.removeFromSuperview()
        view.reportParkedPointer(at: Self.overPane)
        XCTAssertEqual(view.mousePosPushesForTesting, 5, "the parked pointer reports once the cover goes")
        XCTAssertEqual(view.lastPushedMousePosForTesting, CGPoint(x: 200, y: 150))
    }

    private func event(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0,
                pressure: 0))
    }
}
