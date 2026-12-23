import AppKit
import PaneKit
import TabKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class PaneDropWiringTests: WindowTestCase {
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

    private func makeWindow(machineID: String? = nil) throws -> (WindowController, TabController) {
        let c = WindowController(contentRect: NSRect(x: 0, y: 0, width: 1600, height: 900), initialCWD: nil)
        c.mountAndStart()
        controller = c
        let id = c.mintTabID()
        let workspace = WorkspaceController(
            id: c.mintWorkspaceID(), isConfigured: false, name: "api", folder: URL(fileURLWithPath: "/tmp"),
            firstTab: id, machineID: machineID)
        c.appendWorkspace(workspace)
        c.installController(id: id, in: workspace, cwd: nil, config: nil)
        c.reveal(id)
        c.window.contentView?.layoutSubtreeIfNeeded()
        let tab = try XCTUnwrap(c.controller(id))
        tab.split(.vertical)
        c.window.contentView?.layoutSubtreeIfNeeded()
        return (c, tab)
    }

    private func tiled(_ tab: TabController) -> [Int] { tab.tiledFrames.map(\.token) }

    func test_aDropOnASlot_placesThePane() throws {
        let (_, tab) = try makeWindow()
        let panes = tiled(tab)

        tab.onPaneDrop?(panes[1], .rootEdge(.left))

        XCTAssertEqual(tiled(tab), [panes[1], panes[0]])
    }

    func test_aDropInAnOfflineMachinesWorkspace_isRefused() throws {
        let (c, tab) = try makeWindow(machineID: "air")
        let panes = tiled(tab)
        tab.toggleDrawer(.bottom)
        let drawer = try XCTUnwrap(tab.drawerHandle(.bottom)?.token)
        c.listMachines = { [TerminalKit.Machine(id: "air", name: "air", state: .unreachable)] }

        tab.onPaneDrop?(panes[1], .rootEdge(.left))
        tab.onPaneDrop?(drawer, .rootEdge(.left))

        XCTAssertEqual(tiled(tab), panes)
        XCTAssertEqual(tab.drawerHandle(.bottom)?.token, drawer)
    }

    func test_aDrawersPaneDroppedOnASlot_movesAsItsCommandDoes() throws {
        let (_, tab) = try makeWindow()
        let panes = tiled(tab)
        tab.toggleDrawer(.bottom)
        let drawer = try XCTUnwrap(tab.drawerHandle(.bottom))

        tab.onPaneDrop?(drawer.token, .rootEdge(.left))

        XCTAssertEqual(tiled(tab), [drawer.token] + panes)
        XCTAssertNil(tab.drawerHandle(.bottom))
        XCTAssertEqual(tab.focusedPaneToken, drawer.token)
    }

    private func pointer(_ type: NSEvent.EventType, y: CGFloat) throws -> NSEvent {
        if type == .mouseEntered || type == .mouseExited {
            return try XCTUnwrap(
                NSEvent.enterExitEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                    eventNumber: 0, trackingNumber: 0, userData: nil))
        }
        return try XCTUnwrap(
            NSEvent.mouseEvent(
                with: type, location: NSPoint(x: 50, y: y), modifierFlags: [], timestamp: 0, windowNumber: 0,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    func test_aHeaderThatDragsItsPane_holdsTheWindowStillUnderThePointer() throws {
        let (c, _) = try makeWindow()
        let window = c.window
        let header = PaneHeader(
            content: PaneHeader.Content(process: .shell, name: "zsh", path: "~/Dev"), controls: [.close],
            onControl: { _ in })
        header.frame = NSRect(x: 0, y: 870, width: 400, height: 30)
        window.contentView?.addSubview(header)

        header.mouseEntered(with: try pointer(.mouseEntered, y: 880))
        XCTAssertTrue(window.isMovable, "a header with no drag leaves the window as it was")

        header.onDrag = { _, _ in }
        header.mouseEntered(with: try pointer(.mouseEntered, y: 880))
        XCTAssertFalse(window.isMovable)
        header.mouseExited(with: try pointer(.mouseExited, y: 880))
        XCTAssertTrue(window.isMovable)

        header.mouseDown(with: try pointer(.leftMouseDown, y: 880))
        XCTAssertFalse(window.isMovable, "a press the pointer never entered for")
        header.mouseUp(with: try pointer(.leftMouseUp, y: 100))
        XCTAssertTrue(window.isMovable, "a release outside the header")

        header.mouseEntered(with: try pointer(.mouseEntered, y: 880))
        header.removeFromSuperview()
        XCTAssertTrue(window.isMovable)
    }
}
