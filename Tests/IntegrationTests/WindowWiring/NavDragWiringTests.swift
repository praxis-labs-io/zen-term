import AppKit
import TabKit
import TerminalKit
import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class NavDragWiringTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var controller: WindowController?

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalOverride = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
    }

    override func tearDownWithError() throws {
        controller?.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        controller.map { AttentionCenter.shared.forget(windowID: $0.windowID) }
        controller = nil
        TerminalSurfaceFactory.makeOverride = originalOverride
        try super.tearDownWithError()
    }

    private func makeWindow() -> WindowController {
        let c = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 1600, height: 900), initialCWD: nil, sidebarDocked: true)
        c.mountAndStart()
        controller = c
        for name in ["web", "api"] {
            c.workspacesCoordinator.openWorkspace(
                Workspace(title: name, path: URL(fileURLWithPath: "/tmp/\(name)"), tabs: [], env: [:]))
        }
        c.handle(.command(.newTab))
        c.window.contentView?.layoutSubtreeIfNeeded()
        return c
    }

    // The press goes to the view under it, and the drag and the release to the app, as AppKit delivers them.
    private func drag(_ c: WindowController, from start: NSPoint, to end: NSPoint) throws {
        func event(_ type: NSEvent.EventType, _ point: NSPoint) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: 0,
                    windowNumber: c.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        let content = try XCTUnwrap(c.window.contentView)
        let pressed = try XCTUnwrap(content.hitTest(content.convert(start, from: nil)))
        pressed.mouseDown(with: try event(.leftMouseDown, start))
        NSApplication.shared.sendEvent(try event(.leftMouseDragged, end))
        NSApplication.shared.sendEvent(try event(.leftMouseUp, end))
    }

    // A point in a frame measured from the content's top left, as shares of its width and height.
    private func point(_ frame: CGRect, _ x: CGFloat, _ y: CGFloat, in content: NSView) -> NSPoint {
        let top = NSPoint(x: frame.minX + x * frame.width, y: frame.minY + y * frame.height)
        return content.convert(NSPoint(x: top.x, y: content.bounds.height - top.y), to: nil)
    }

    func test_aPressOnATabChip_thatTravelsPastAnother_reordersTheTabs() throws {
        let c = makeWindow()
        let before = c.activeWorkspace.tabIDs
        let content = try XCTUnwrap(c.window.contentView)
        let chips = c.tabBar.chipFrames(in: content).map(\.frame)

        try drag(c, from: point(chips[0], 0.5, 0.5, in: content), to: point(chips[1], 0.9, 0.5, in: content))

        XCTAssertEqual(c.activeWorkspace.tabIDs, [before[1], before[0]])
    }

    func test_aPressOnAWorkspaceRow_thatTravelsPastAnother_reordersTheNav_andSwitchesNothing() throws {
        let c = makeWindow()
        let before = c.workspaces.map(\.id)
        let shown = c.activeWorkspace.id
        let content = try XCTUnwrap(c.window.contentView)
        let rows = c.sidebar.view.rowFrames(in: content).map(\.frame)

        try drag(c, from: point(rows[0], 0.5, 0.5, in: content), to: point(rows[1], 0.5, 0.9, in: content))

        XCTAssertEqual(c.workspaces.map(\.id), [before[1], before[0], before[2]])
        XCTAssertEqual(c.activeWorkspace.id, shown)
    }
}
