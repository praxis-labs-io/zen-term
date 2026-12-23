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

    func test_theWindowMovesOnlyWhenItStartsTheMove_andNeverUnderAPaneOrItsHeader() throws {
        let (c, _) = try makeWindow()
        let header = PaneHeader(
            content: PaneHeader.Content(process: .shell, name: "zsh", path: "~/Dev"), controls: [.close],
            onControl: { _ in })

        XCTAssertFalse(c.window.isMovable)
        XCTAssertFalse(c.window.isMovableByWindowBackground)
        XCTAssertFalse(HostWindow.movesWindow(pressOn: header))
        let panel = PanelHostView(content: NSView(), header: header, onFocusRequest: {})
        XCTAssertFalse(HostWindow.movesWindow(pressOn: panel))
        var inside = panel.subviews
        var checked = 0
        while let view = inside.popLast() {
            checked += 1
            XCTAssertFalse(HostWindow.movesWindow(pressOn: view), "\(type(of: view)) inside a pane's card")
            inside += view.subviews
        }
        XCTAssertGreaterThan(checked, 3, "the card's own views were checked")
        let (sidebar, row) = (NSView(), NSView())
        sidebar.addSubview(row)
        c.window.contentView?.addSubview(sidebar)
        XCTAssertTrue(HostWindow.movesWindow(pressOn: row), "a plain view outside a pane")
        XCTAssertTrue(HostWindow.movesWindow(pressOn: c.window.contentView))
        XCTAssertTrue(HostWindow.movesWindow(pressOn: nil))
    }
}
