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

    func test_aPressAnywhereOnAPanesCard_hitsAViewThatDoesNotMoveTheWindow() throws {
        let (c, _) = try makeWindow()
        let header = PaneHeader(
            content: PaneHeader.Content(process: .shell, name: "zsh", path: "~/Dev"), controls: [.close],
            onControl: { _ in })
        let content = NSView()
        let panel = PanelHostView(content: content, header: header, onFocusRequest: {})
        panel.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        c.window.contentView?.addSubview(panel)
        panel.layoutSubtreeIfNeeded()

        XCTAssertTrue(c.window.isMovable)
        XCTAssertTrue(c.window.isMovableByWindowBackground)
        var padding = 0
        for x in stride(from: CGFloat(1), to: 400, by: 7) {
            for y in stride(from: CGFloat(1), to: 300, by: 3) {
                guard let hit = panel.hitTest(NSPoint(x: x, y: y)), !hit.isDescendant(of: content),
                    !sequence(first: hit, next: \.superview).contains(where: { $0 is IconButton })
                else { continue }
                if hit === panel { padding += 1 }
                XCTAssertFalse(hit.mouseDownCanMoveWindow, "\(type(of: hit)) at \(x),\(y)")
            }
        }
        XCTAssertGreaterThan(padding, 50, "the card's padding was pressed")
    }

    func test_aPaneCardUnderTheTitlebar_isCoveredByAViewThatRefusesTheWindowMove() throws {
        let (c, _) = try makeWindow()
        let contentView = try XCTUnwrap(c.window.contentView)
        let frameView = try XCTUnwrap(contentView.superview)
        let header = PaneHeader(
            content: PaneHeader.Content(process: .shell, name: "zsh", path: "~/Dev"), controls: [.close],
            onControl: { _ in })
        let panel = PanelHostView(content: NSView(), header: header, onFocusRequest: {})
        panel.frame = NSRect(x: 300, y: contentView.bounds.maxY - 308, width: 400, height: 300)
        contentView.addSubview(panel)

        c.window.update()

        let card = panel.convert(panel.bounds, to: nil)
        let covering: () -> [TitlebarStillView] = {
            frameView.descendants(ofType: TitlebarStillView.self).filter {
                let covered = $0.convert($0.bounds, to: nil)
                return covered.minX == card.minX && covered.maxX == card.maxX && covered.maxY == card.maxY
                    && covered.height > 0
            }
        }
        XCTAssertEqual(covering().count, 1)
        XCTAssertEqual(covering().first?.mouseDownCanMoveWindow, false)

        panel.removeFromSuperview()
        c.window.update()

        XCTAssertTrue(covering().isEmpty)
    }
}
