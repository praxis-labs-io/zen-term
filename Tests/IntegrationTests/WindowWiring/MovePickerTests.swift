import AppKit
import TabKit
import TerminalKit
import WorktreeKit
import XCTest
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
        closeWindow()
        TerminalSurfaceFactory.makeOverride = originalOverride
        try super.tearDownWithError()
    }

    private func closeWindow() {
        controller?.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        controller.map { AttentionCenter.shared.forget(windowID: $0.windowID) }
        controller = nil
        spawned = []
    }

    // Workspace `api` with two tabs, the showing one split in two, and a second workspace `web`.
    private func makeWindow() throws -> WindowController {
        let c = WindowController(contentRect: NSRect(x: 0, y: 0, width: 1600, height: 900), initialCWD: nil)
        c.mountAndStart()
        controller = c
        for name in ["web", "api"] {
            c.workspacesCoordinator.openWorkspace(
                Workspace(title: name, path: URL(fileURLWithPath: "/tmp/\(name)"), tabs: [], env: [:]))
        }
        c.handle(.newTab)
        c.handle(.splitVertical)
        c.window.contentView?.layoutSubtreeIfNeeded()
        return c
    }

    private func picker(_ c: WindowController, _ command: ReservedChord) throws -> MovePickerOverlay {
        c.handle(command)
        return try XCTUnwrap(c.modal?.overlay as? MovePickerOverlay)
    }

    private func destinations(_ picker: MovePickerOverlay) -> [MoveDestinations.Row] {
        picker.rows.compactMap { if case .destination(let row) = $0 { row } else { nil } }
    }

    private func choose(_ title: String, in picker: MovePickerOverlay) throws {
        try choose(XCTUnwrap(destinations(picker).first { $0.title == title }, "no row titled \(title)"), in: picker)
    }

    private func choose(_ destination: MoveDestinations.Row, in picker: MovePickerOverlay) throws {
        picker.activateRow(at: try XCTUnwrap(picker.rows.firstIndex(of: .destination(destination))))
    }

    func test_everyPaneRow_movesTheFocusedPaneThere_andFocusFollows() throws {
        let titles = try destinations(picker(makeWindow(), .movePaneTo)).map(\.title)
        XCTAssertEqual(titles.count, 8, "two drawers, three new tabs and three other tabs: \(titles)")
        closeWindow()

        for index in titles.indices {
            let c = try makeWindow()
            let token = try XCTUnwrap(c.activeWorkspace.activeController?.focusedPaneToken)
            let open = try picker(c, .movePaneTo)
            let row = destinations(open)[index]

            try choose(row, in: open)

            XCTAssertNil(c.modal, row.title)
            let arrived = try XCTUnwrap(c.pane(token: token), row.title)
            XCTAssertEqual(c.activeWorkspace.activeID, arrived.tab, row.title)
            XCTAssertEqual(c.controller(arrived.tab)?.focusedPaneToken, token, row.title)
            switch row.target {
            case .pane(.drawer(let edge, _)): XCTAssertEqual(arrived.pane.drawer, edge, row.title)
            case .pane(.tab(let id)): XCTAssertEqual(arrived.tab, id, row.title)
            case .pane(.newTab(let id)):
                XCTAssertEqual(c.workspaceID(of: arrived.tab), id ?? c.activeWorkspace.id, row.title)
                XCTAssertEqual(c.controller(arrived.tab)?.isSinglePane, true, row.title)
            case .workspace: XCTFail("a pane row moves a pane")
            }
            closeWindow()
        }
    }

    func test_aDrawersPane_swapsWithAnOccupantNamedOnItsRow_andReturnsToTheLayout() throws {
        let c = try makeWindow()
        let tab = try XCTUnwrap(c.activeWorkspace.activeController)
        let token = try XCTUnwrap(tab.focusedPaneToken)
        let moving = try XCTUnwrap(c.pane(token: token)?.pane.surfaceID)
        let staying = try XCTUnwrap(tab.paneHandles.first { $0.token != token }?.surfaceID)
        try choose("Bottom Drawer", in: picker(c, .movePaneTo))
        tab.focus(surface: staying)
        let other = try XCTUnwrap(tab.focusedPaneToken)
        XCTAssertNotEqual(other, token)
        tab.updateRecord(pane: token) { $0.name = "tests" }

        let open = try picker(c, .movePaneTo)

        XCTAssertEqual(destinations(open).first?.detail, "Swaps With tests")
        open.cancel()
        tab.focus(surface: moving)
        try choose("Tab Layout", in: picker(c, .movePaneTo))
        XCTAssertNil(try XCTUnwrap(c.pane(token: token)).pane.drawer)
    }

    func test_aTabRow_movesTheShowingTabThere_andFocusFollows() throws {
        let c = try makeWindow()
        let tab = try XCTUnwrap(c.activeWorkspace.activeID)
        let open = try picker(c, .moveTabTo)
        let rows = destinations(open)
        XCTAssertFalse(rows.map(\.title).contains("api"))

        try choose("web", in: open)

        XCTAssertEqual(c.activeWorkspace.name, "web")
        XCTAssertEqual(c.activeWorkspace.activeID, tab)
    }

    func test_tabRowsListTheTabShownLastFirst() throws {
        let c = try makeWindow()
        let api = c.activeWorkspace
        let web = try XCTUnwrap(c.workspaces.first { $0.name == "web" })
        c.activate(web.id)
        c.activate(api.id)

        let first = try XCTUnwrap(destinations(picker(c, .movePaneTo)).first { !$0.detail.isEmpty })

        XCTAssertEqual(first.detail, "web")
    }
}
