import AppKit
import ControlProtocol
import TerminalKit
import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class ControlListingTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var originalConfig: GeneralConfig!
    private var controller: WindowController?
    private var spawned: [RecordingSurface] = []
    private let originalPresence = WindowController.isPresent
    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        WindowController.isPresent = { _ in true }
        originalOverride = TerminalSurfaceFactory.makeOverride
        originalConfig = GeneralConfig.current
        TerminalSurfaceFactory.makeOverride = { [weak self] in
            let surface = RecordingSurface()
            self?.spawned.append(surface)
            return surface
        }
        GeneralConfig.setCurrentForTesting(.builtIn)
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-listing-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        controller?.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        controller.map { AttentionCenter.shared.forget(windowID: $0.windowID) }
        controller = nil
        spawned = []
        TerminalSurfaceFactory.makeOverride = originalOverride
        GeneralConfig.setCurrentForTesting(originalConfig)
        WindowController.isPresent = originalPresence
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private func makeWindow() -> WindowController {
        let c = WindowController(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), initialCWD: nil)
        c.mountAndStart()
        controller = c
        return c
    }

    private func token(of surface: RecordingSurface) throws -> Int {
        try XCTUnwrap(surface.lastConfig?.environment["ZEN_PANE"].flatMap(Int.init))
    }

    private func view(_ c: WindowController, of pane: ControlAddress.Pane? = nil) throws -> ViewResult {
        var reply: ControlReply?
        ControlResponder(windows: { [c] }, keyWindow: { c }).respond(
            to: ControlRequest(id: 1, cmd: .view, args: ControlArgs(pane: pane))
        ) { reply = $0 }
        return try XCTUnwrap(try XCTUnwrap(reply).get() as? ViewResult)
    }

    private func openWorktree(in c: WindowController) {
        let parent = Workspace(title: "alpha", path: FileManager.default.temporaryDirectory, tabs: [], env: [:])
        let worktree = Worktree(path: root, branch: "one", head: "0000000", isLocked: false)
        c.openWorkspaceForTesting(
            Workspace(title: "alpha: one", path: root, tabs: [], env: [:]),
            origin: WorktreeOrigin(parent: parent, worktree: worktree))
    }

    func test_listsABackgroundWorkspaceAndAnOpenDrawer() throws {
        let c = makeWindow()
        let backgroundPane = try XCTUnwrap(spawned.first)
        backgroundPane.title = "vim notes.md"
        backgroundPane.currentDirectory = URL(fileURLWithPath: "/tmp/notes")
        backgroundPane.isBusy = true
        backgroundPane.delegate?.surface(
            backgroundPane,
            didPostNotification: TerminalNotification(title: "Claude Code", body: "Claude needs your permission"))
        drainMainQueue()

        openWorktree(in: c)
        let worktreePane = try XCTUnwrap(spawned.last)
        c.handle(.toggleBottomDrawer)
        let drawer = try XCTUnwrap(spawned.last)
        XCTAssertFalse(drawer === worktreePane, "opening the drawer spawns its own surface")

        let window = try XCTUnwrap(try view(c).windows.first)
        XCTAssertEqual(window.id, "w\(c.windowID)")
        XCTAssertEqual(window.workspaces.map(\.title), [c.workspaceNamesForTesting[0], "alpha: one"])

        let background = window.workspaces[0]
        XCTAssertFalse(background.active)
        XCTAssertFalse(background.configured)
        XCTAssertNil(background.worktree)
        let backgroundTab = try XCTUnwrap(background.tabs.first)
        XCTAssertEqual(backgroundTab.id, "w\(c.windowID).t1")
        XCTAssertTrue(backgroundTab.active, "the active tab of a workspace in the background")
        let canvas = try XCTUnwrap(backgroundTab.size)
        XCTAssertEqual(
            backgroundTab.panes,
            [
                ListResult.Pane(
                    token: try token(of: backgroundPane), drawer: nil, title: "vim notes.md", cwd: "/tmp/notes",
                    busy: true, agent: ListResult.Agent(name: "Claude Code", state: .waiting),
                    bounds: ListResult.Bounds(x: 0, y: 0, width: canvas.width, height: canvas.height))
            ])

        let active = window.workspaces[1]
        XCTAssertTrue(active.active)
        XCTAssertEqual(active.folder, root.path)
        XCTAssertEqual(
            active.worktree, ListResult.Worktree(name: "one", parent: FileManager.default.temporaryDirectory.path))
        let activeTab = try XCTUnwrap(active.tabs.first)
        XCTAssertEqual(activeTab.panes.map(\.token), [try token(of: worktreePane), try token(of: drawer)])
        XCTAssertEqual(activeTab.panes.map(\.drawer), [nil, .bottom])
        XCTAssertEqual(activeTab.panes.map(\.agent), [nil, nil])
    }

    func test_viewOfOnePane_holdsOnlyThePathToIt() throws {
        let c = makeWindow()
        openWorktree(in: c)
        c.handle(.toggleBottomDrawer)
        let drawer = try token(of: try XCTUnwrap(spawned.last))

        let shown = try view(c, of: .token(drawer))

        let workspace = try XCTUnwrap(shown.windows.first?.workspaces.first)
        XCTAssertEqual(shown.windows.flatMap(\.workspaces).count, 1)
        XCTAssertEqual(workspace.title, "alpha: one")
        XCTAssertEqual(workspace.tabs.count, 1)
        XCTAssertEqual(shown.pane?.token, drawer)
        XCTAssertEqual(shown.pane?.drawer, .bottom)
        XCTAssertEqual(workspace.tabs[0].panes.count, 1)
    }

    func test_aHiddenTab_reportsTheCanvasOfTheWindowAsItIsNow_andAOnePaneViewKeepsItsSize() throws {
        let c = makeWindow()
        let hidden = try token(of: try XCTUnwrap(spawned.first))
        c.newTabForTesting()
        c.window.setContentSize(NSSize(width: 1300, height: 850))
        c.window.contentView?.layoutSubtreeIfNeeded()

        let tabs = try XCTUnwrap(try view(c).windows.first?.workspaces.first?.tabs)
        let shown = try view(c, of: .token(hidden))

        XCTAssertEqual(tabs.count, 2)
        XCTAssertNotNil(tabs[1].size)
        XCTAssertEqual(tabs[0].size, tabs[1].size, "the hidden tab is laid out to the canvas the window has now")
        XCTAssertEqual(
            tabs[0].panes.first?.bounds?.width, tabs[0].size?.width, "a tab's one pane spans its canvas")
        XCTAssertEqual(shown.windows.first?.workspaces.first?.tabs.first?.size, tabs[0].size)
        XCTAssertEqual(shown.pane?.bounds, tabs[0].panes.first?.bounds)
        let listed = ListResult.Workspace(try XCTUnwrap(shown.windows.first?.workspaces.first))
        XCTAssertEqual(listed.tabs.first?.size, tabs[0].size)
    }

    func test_viewOmitsBoundsWhileAClosedDrawerSlidesOut() throws {
        let window = makeWindow()
        window.handle(.toggleBottomDrawer)
        let drawer = try XCTUnwrap(spawned.last)
        let address = ControlAddress.Pane.token(try token(of: drawer))
        XCTAssertNotNil(try view(window, of: address).pane?.bounds)

        Motion.isReduceMotionEnabled = { false }
        window.handle(.toggleBottomDrawer)

        XCTAssertNotNil(drawer.view.window)
        XCTAssertNil(try view(window, of: address).pane?.bounds)
        landings.land()
    }

    func test_viewOfAPaneNoWindowShows_isNotFound() {
        let c = makeWindow()
        var reply: ControlReply?
        ControlResponder(windows: { [c] }, keyWindow: { c }).respond(
            to: ControlRequest(id: 1, cmd: .view, args: ControlArgs(pane: .name("t999")))
        ) { reply = $0 }
        guard case .failure(let error)? = reply else {
            return XCTFail("expected not_found, got \(String(describing: reply))")
        }
        XCTAssertEqual(error.code, .notFound)
    }

    func test_locatesADrawerByItsToken() throws {
        let c = makeWindow()
        c.handle(.toggleBottomDrawer)
        let drawer = try XCTUnwrap(spawned.last)
        let responder = ControlResponder(windows: { [c] }, keyWindow: { c })

        let found = try XCTUnwrap(responder.locate(pane: try token(of: drawer)))

        XCTAssertTrue(found.window === c)
        XCTAssertEqual(found.tab, c.activeTabIDForTesting)
        XCTAssertEqual(found.pane.drawer, .bottom)
        XCTAssertTrue(found.pane.surface === drawer)
        XCTAssertNil(responder.locate(pane: Int.max))
    }

}
