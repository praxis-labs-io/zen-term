import AppKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

// Windowless, so no pane is under the pointer and only a drag the view owns reports.
@Suite(.leakChecked)
@MainActor
struct GhosttyHostViewPointerTests {
    struct Button: CustomTestStringConvertible, Sendable {
        let name: String
        let number: Int
        let down: NSEvent.EventType
        let dragged: NSEvent.EventType
        let up: NSEvent.EventType

        var testDescription: String { name }
    }

    nonisolated static let buttons = [
        Button(name: "left", number: 0, down: .leftMouseDown, dragged: .leftMouseDragged, up: .leftMouseUp),
        Button(name: "right", number: 1, down: .rightMouseDown, dragged: .rightMouseDragged, up: .rightMouseUp),
        Button(name: "other", number: 2, down: .otherMouseDown, dragged: .otherMouseDragged, up: .otherMouseUp),
    ]

    private static let point = NSPoint(x: 120, y: 40)

    init() { _ = NSApplication.shared }

    @Test(arguments: buttons)
    func aPressOwnsTheDragUntilItsRelease(_ button: Button) throws {
        var buttonsDown = 0
        let view = GhosttyHostView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        view.pressedMouseButtons = { buttonsDown }

        buttonsDown = 1 << button.number
        try send(button.down, to: view)
        try send(button.dragged, to: view)
        #expect(view.mousePosPushesForTesting == 1, "the drag a press took reports from outside the pane")
        #expect(view.lastPushedMousePosForTesting == CGPoint(x: 120, y: 260))

        try send(button.up, to: view)
        try send(button.dragged, to: view)
        #expect(view.mousePosPushesForTesting == 2, "the release ended the drag, so the next move retires")
        #expect(view.lastPushedMousePosForTesting == CGPoint(x: -1, y: -1))
    }

    // Presses and releases are per button, so the right release must not end the left drag.
    @Test func aRightReleaseKeepsTheLeftDrag() throws {
        var buttonsDown = 1
        let view = GhosttyHostView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        view.pressedMouseButtons = { buttonsDown }
        try send(.leftMouseDown, to: view)
        buttonsDown = 3
        try send(.rightMouseDown, to: view)

        buttonsDown = 1
        try send(.rightMouseUp, to: view)
        try send(.leftMouseDragged, to: view)

        #expect(view.mousePosPushesForTesting == 2, "the left drag still reports after the right release")
        #expect(view.lastPushedMousePosForTesting == CGPoint(x: 120, y: 260))
    }

    @Test func anExitRetiresTheDraggedPointerOnceTheButtonsAreUp() throws {
        var buttonsDown = 1
        let view = GhosttyHostView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        view.pressedMouseButtons = { buttonsDown }
        try send(.leftMouseDown, to: view)
        try send(.leftMouseDragged, to: view)

        buttonsDown = 0
        view.mouseExited(
            with: try #require(
                NSEvent.enterExitEvent(
                    with: .mouseExited, location: Self.point, modifierFlags: [], timestamp: 0, windowNumber: 0,
                    context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)))

        #expect(view.mousePosPushesForTesting == 2)
        #expect(view.lastPushedMousePosForTesting == CGPoint(x: -1, y: -1))
    }

    private func send(_ type: NSEvent.EventType, to view: GhosttyHostView) throws {
        let event = try #require(
            NSEvent.mouseEvent(
                with: type, location: Self.point, modifierFlags: [], timestamp: 0, windowNumber: 0,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
        switch type {
        case .leftMouseDown: view.mouseDown(with: event)
        case .leftMouseDragged: view.mouseDragged(with: event)
        case .leftMouseUp: view.mouseUp(with: event)
        case .rightMouseDown: view.rightMouseDown(with: event)
        case .rightMouseDragged: view.rightMouseDragged(with: event)
        case .rightMouseUp: view.rightMouseUp(with: event)
        case .otherMouseDown: view.otherMouseDown(with: event)
        case .otherMouseDragged: view.otherMouseDragged(with: event)
        case .otherMouseUp: view.otherMouseUp(with: event)
        default: Issue.record("\(type) is not a button event")
        }
    }
}
