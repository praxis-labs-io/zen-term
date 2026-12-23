import AppKit
import ControlProtocol
import TerminalKit
import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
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

    func test_workspaceMove_answersTheNewOrder_keepsTheActiveWorkspace_andRefusesAtTheEnd_orForALoneWorktree() throws {
        let c = makeWindow()
        openWorktree(in: c)
        let active = c.activeWorkspaceID
        let first = try XCTUnwrap(c.workspaces.first?.name)
        func move(_ workspace: String, by step: Int) throws -> ControlReply {
            var reply: ControlReply?
            ControlResponder(windows: { [c] }, keyWindow: { c }).respond(
                to: ControlRequest(id: 1, cmd: .workspaceMove, args: ControlArgs(workspace: workspace, step: step))
            ) { reply = $0 }
            return try XCTUnwrap(reply)
        }
        let before = c.order.navigableWorkspaces

        let moved = try XCTUnwrap(try move(first, by: 1).get() as? WorkspaceMoveResult)

        XCTAssertEqual(moved.workspaces.first?.title, "alpha: one")
        XCTAssertEqual(moved.workspaces.first?.worktree?.name, "one")
        XCTAssertEqual(moved.workspaces.count, before.count)
        XCTAssertEqual(c.order.navigableWorkspaces, before.reversed())
        XCTAssertEqual(c.activeWorkspaceID, active)
        for (workspace, step) in [(first, 1), ("alpha: one", 1)] {
            guard case .failure(let error) = try move(workspace, by: step) else {
                XCTFail("\(workspace) moved past its end")
                continue
            }
            XCTAssertEqual(error.code, .refused)
        }
    }

    func test_anotherMacsReorderShowsInTheOpenWindow() throws {
        let c = makeWindow()
        openWorktree(in: c)
        let shown = c.layout(address: { _ in nil })
        XCTAssertEqual(shown.count, 2)

        IncomingLayout(workspaces: shown.reversed(), machine: nil, address: { _ in nil }, detach: { _ in })
            .apply(to: [c], openingIn: c)

        XCTAssertEqual(c.layout(address: { _ in nil }).map(\.key), shown.map(\.key).reversed())
    }
}
