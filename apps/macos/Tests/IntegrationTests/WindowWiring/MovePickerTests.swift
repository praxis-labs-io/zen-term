import AppKit
import TabKit
import TerminalKit
import WorktreeKit
import XCTest
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class MovePickerTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var controller: WindowController?
    private var spawned: [RecordingSurface] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalOverride = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { [weak self] in
            let surface = RecordingSurface()
            self?.spawned.append(surface)
            return surface
        }
    }

    override func tearDownWithError() throws {
        controller?.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        controller.map { AttentionCenter.shared.forget(windowID: $0.windowID) }
        controller = nil
        spawned = []
        TerminalSurfaceFactory.makeOverride = originalOverride
        try super.tearDownWithError()
    }

    private func makeWindow() throws -> WindowController {
        let c = WindowController(contentRect: NSRect(x: 0, y: 0, width: 1600, height: 900), initialCWD: nil)
        c.mountAndStart()
        controller = c
        for name in ["web", "api"] {
            c.workspacesCoordinator.openWorkspace(
                Workspace(title: name, path: URL(fileURLWithPath: "/tmp/\(name)"), tabs: [], env: [:]))
        }
        c.handle(.command(.newTab))
        c.handle(.command(.splitVertical))
        c.window.contentView?.layoutSubtreeIfNeeded()
        return c
    }

    private func picker(_ c: WindowController, _ command: KeyAction) throws -> MovePickerOverlay {
        c.handle(command)
        return try XCTUnwrap(c.modal?.overlay as? MovePickerOverlay)
    }

    private func destinations(_ picker: MovePickerOverlay) -> [MoveDestinations.Row] {
        picker.rows.compactMap { if case .destination(let row) = $0 { row } else { nil } }
    }

    private func choose(_ title: String, in picker: MovePickerOverlay) throws {
        let row = try XCTUnwrap(destinations(picker).first { $0.title == title }, "no row titled \(title)")
        try choose(row, in: picker)
    }

    private func choose(_ destination: MoveDestinations.Row, in picker: MovePickerOverlay) throws {
        picker.activateRow(at: try XCTUnwrap(picker.rows.firstIndex(of: .destination(destination))))
    }

    private func assertFocusFollowed(
        _ token: Int, in c: WindowController, line: UInt = #line
    ) throws -> (tab: TabID, pane: PaneHandle) {
        XCTAssertNil(c.modal, line: line)
        let arrived = try XCTUnwrap(c.pane(token: token), line: line)
        XCTAssertEqual(c.activeWorkspace.activeID, arrived.tab, line: line)
        XCTAssertEqual(c.controller(arrived.tab)?.focusedPaneToken, token, line: line)
        return arrived
    }

    func test_eachKindOfPaneRow_movesTheFocusedPaneThere_andFocusFollows() throws {
        let c = try makeWindow()
        let home = try XCTUnwrap(c.activeWorkspace.activeID)
        let tab = try XCTUnwrap(c.activeWorkspace.activeController)
        let token = try XCTUnwrap(tab.focusedPaneToken)
        let moving = try XCTUnwrap(c.pane(token: token)?.pane.surfaceID)
        let staying = try XCTUnwrap(tab.paneHandles.first { $0.token != token }?.surfaceID)
        let web = try XCTUnwrap(c.workspaces.first { $0.name == "web" })

        try choose("Bottom Drawer", in: picker(c, .command(.movePaneTo)))
        XCTAssertEqual(try assertFocusFollowed(token, in: c).pane.drawer, .bottom)
        try choose("Right Drawer", in: picker(c, .command(.movePaneTo)))
        XCTAssertEqual(try assertFocusFollowed(token, in: c).pane.drawer, .right)
        tab.updateRecord(pane: token) { $0.name = "tests" }
        tab.focus(surface: staying)
        let swapping = try picker(c, .command(.movePaneTo))
        XCTAssertEqual(destinations(swapping).first { $0.title == "Right Drawer" }?.detail, "Swaps With tests")
        swapping.cancel()
        tab.focus(surface: moving)
        try choose("Tab Layout", in: picker(c, .command(.movePaneTo)))
        XCTAssertNil(try assertFocusFollowed(token, in: c).pane.drawer)

        try choose("Scratch", in: picker(c, .command(.movePaneTo)))
        XCTAssertEqual(c.floats.scratch(in: home)?.token, token)
        XCTAssertTrue(c.floats.showsScratch(in: home))
        c.floats.close()
        let overScratch = try picker(c, .command(.movePaneTo))
        XCTAssertEqual(destinations(overScratch).first { $0.title == "Scratch" }?.detail, "Swaps With tests")
        overScratch.cancel()
        XCTAssertNoThrow(try c.workspacesCoordinator.movePane(token, to: .tab(home), following: true).get())

        try choose("New Tab", in: picker(c, .command(.movePaneTo)))
        let alone = try assertFocusFollowed(token, in: c).tab
        XCTAssertNotEqual(alone, home)
        XCTAssertEqual(c.workspaceID(of: alone), c.workspaceID(of: home))
        try choose("New Tab in web", in: picker(c, .command(.movePaneTo)))
        XCTAssertEqual(c.workspaceID(of: try assertFocusFollowed(token, in: c).tab), web.id)

        let back = try picker(c, .command(.movePaneTo))
        let shownLast = try XCTUnwrap(destinations(back).first { !$0.detail.isEmpty })
        XCTAssertEqual(shownLast.target, .pane(.tab(home)))
        try choose(shownLast, in: back)
        XCTAssertEqual(try assertFocusFollowed(token, in: c).tab, home)
    }

    func test_aTabRow_movesTheShowingTabThere_andFocusFollows() throws {
        let c = try makeWindow()
        let tab = try XCTUnwrap(c.activeWorkspace.activeID)
        let open = try picker(c, .command(.moveTabTo))
        XCTAssertFalse(destinations(open).map(\.title).contains("api"))

        try choose("web", in: open)

        XCTAssertEqual(c.activeWorkspace.name, "web")
        XCTAssertEqual(c.activeWorkspace.activeID, tab)
    }

    func test_aTabsMenu_movesTheClickedTab_whileAnotherIsActive() throws {
        let c = try makeWindow()
        let clicked = try XCTUnwrap(c.activeTabIDs.first)
        XCTAssertNotEqual(c.activeWorkspace.activeID, clicked)
        let home = c.activeWorkspace
        let move = try XCTUnwrap(
            c.tabBar.menuItems(for: clicked).flatMap { $0 }.first { $0.title == "Move Tab To…" })

        c.handle(.command(.openSettings))
        let settings = try XCTUnwrap(c.modal?.overlay as? SettingsOverlay)
        move.run()
        XCTAssertTrue(settings.isDismissing, "the picker takes the place of an open card")
        try choose("web", in: try XCTUnwrap(c.modal?.overlay as? MovePickerOverlay))

        XCTAssertEqual(c.activeWorkspace.name, "web")
        XCTAssertEqual(c.activeWorkspace.activeID, clicked)
        XCTAssertFalse(home.tabIDs.contains(clicked))
    }
}
