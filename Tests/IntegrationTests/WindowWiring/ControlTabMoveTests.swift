import AppKit
import ControlProtocol
import LayoutKit
import TabKit
import TerminalKit
import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class ControlTabMoveTests: WindowTestCase {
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

    private func makeWindow() -> WindowController {
        let c = WindowController(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), initialCWD: nil)
        c.mountAndStart()
        controller = c
        c.workspacesCoordinator.openWorkspace(
            Workspace(title: "api", path: URL(fileURLWithPath: "/tmp"), tabs: [], env: [:]))
        return c
    }

    private func move(_ c: WindowController, _ args: ControlArgs) throws -> ControlReply {
        var reply: ControlReply?
        ControlResponder(windows: { [c] }, keyWindow: { c }).respond(
            to: ControlRequest(id: 1, cmd: .tabMove, args: args)
        ) { reply = $0 }
        return try XCTUnwrap(reply)
    }

    private func address(_ tab: TabID, in c: WindowController) -> String {
        ControlAddress.tab(window: c.windowID, tab: tab.raw)
    }

    private func home(in c: WindowController) throws -> WorkspaceController {
        try XCTUnwrap(c.workspaces.first { $0.name != "api" })
    }

    func test_aMovedTabKeepsItsDrawerScratchAndFloat_andTheUserStaysInTheWorkspaceItLeft() throws {
        let c = makeWindow()
        let target = try home(in: c)
        c.handle(.newTab)
        let source = try XCTUnwrap(c.workspaces.first { $0.name == "api" })
        let moved = try XCTUnwrap(source.activeID)
        let tab = try XCTUnwrap(source.controller(moved))
        c.handle(.toggleBottomDrawer)
        c.handle(.toggleToolFloat(ToolFloat.scratch.id))
        c.handle(.toggleToolFloat(ToolFloat.scratch.id))
        XCTAssertNotNil(c.openFloatPane(in: moved, running: nil, cwd: nil))
        let panes = c.controlCoordinator.panes(in: moved, of: tab).map(\.token)
        XCTAssertEqual(panes.count, 4)

        let reply = try move(c, ControlArgs(workspace: target.name, tab: address(moved, in: c)))

        let result = try XCTUnwrap(try reply.get() as? TabMoveResult)
        XCTAssertEqual(result.tabs.last?.id, address(moved, in: c))
        XCTAssertEqual(target.tabIDs.last, moved)
        XCTAssertTrue(target.controller(moved) === tab)
        XCTAssertNotEqual(target.activeID, moved)
        XCTAssertEqual(c.controlCoordinator.panes(in: moved, of: tab).map(\.token), panes)
        XCTAssertTrue(spawned.allSatisfy { !$0.terminated })
        XCTAssertEqual(c.activeWorkspaceID, source.id)
        XCTAssertFalse(source.tabIDs.contains(moved))
        XCTAssertNotNil(source.activeController?.view.superview)
        XCTAssertNil(tab.view.superview)
    }

    func test_theLastTabOutClosesItsWorkspace_andFocusShowsTheTabWhereItLands() throws {
        let c = makeWindow()
        let target = try home(in: c)
        let source = try XCTUnwrap(c.workspaces.first { $0.name == "api" })
        let moved = try XCTUnwrap(source.activeID)

        _ = try move(c, ControlArgs(workspace: target.name, tab: address(moved, in: c), focus: true)).get()

        XCTAssertEqual(c.workspaces.map(\.id), [target.id])
        XCTAssertEqual(c.activeWorkspaceID, target.id)
        XCTAssertEqual(target.activeID, moved)
        XCTAssertNotNil(target.activeController?.view.superview)
        XCTAssertTrue(spawned.allSatisfy { !$0.terminated })
    }

    func test_aFocusedMoveIntoTheWorkspaceOnScreen_mountsTheMovedTab() throws {
        let c = makeWindow()
        let api = try XCTUnwrap(c.workspaces.first { $0.name == "api" })
        let other = try home(in: c)
        let moved = try XCTUnwrap(other.activeID)
        let shown = try XCTUnwrap(api.activeController)

        _ = try move(c, ControlArgs(workspace: "api", tab: address(moved, in: c), focus: true)).get()

        XCTAssertEqual(api.activeID, moved)
        XCTAssertNotNil(api.activeController?.view.superview)
        XCTAssertNil(shown.view.superview)
    }

    func test_afterARestore_theSourceLacksTheMovedTab_andTheTargetHoldsItOnceWithNoRecipe() throws {
        let config = Workspace(
            title: "recipes", path: URL(fileURLWithPath: "/usr"),
            tabs: [Workspace.Tab(name: "one"), Workspace.Tab(name: "two"), Workspace.Tab(name: "three")],
            env: ["FROM": "recipes"])
        let api = Workspace(title: "api", path: URL(fileURLWithPath: "/tmp"), tabs: config.tabs, env: [:])
        let c = makeWindow()
        let target = try XCTUnwrap(c.workspaces.first { $0.name == "api" })
        c.workspacesCoordinator.openWorkspace(config)
        let source = try XCTUnwrap(c.workspaces.first { $0.name == "recipes" })
        let moved = source.tabIDs[1]
        let key = try XCTUnwrap(source.controller(moved)?.key)

        _ = try move(c, ControlArgs(workspace: "api", tab: address(moved, in: c))).get()
        XCTAssertEqual(c.controller(moved)?.workspaceEnv, [:])
        let restore = LayoutRestore(
            document: LayoutDocument(workspaces: c.layout(address: { _ in nil })), live: [], views: [],
            configs: [config, api], repoRoot: { _ in nil })
        let second = WindowController(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), initialCWD: nil)
        second.restore(try XCTUnwrap(restore.windows.first).workspaces, active: 0)

        let restoredSource = try XCTUnwrap(second.workspaces.first { $0.key == source.key })
        let restoredTarget = try XCTUnwrap(second.workspaces.first { $0.key == target.key })
        XCTAssertEqual(restoredSource.tabIDs.compactMap { restoredSource.controller($0)?.recipeTab }, [0, 2])
        XCTAssertEqual(second.allTabControllers.filter { $0.key == key }.count, 1)
        let arrived = try XCTUnwrap(restoredTarget.controllers.first { $0.key == key })
        XCTAssertNil(arrived.recipeTab)
        second.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        AttentionCenter.shared.forget(windowID: second.windowID)
    }

    func test_aMoveToAnotherMachine_orNowhereNew_isRefused() throws {
        let c = makeWindow()
        let source = try XCTUnwrap(c.workspaces.first { $0.name == "api" })
        let moved = try XCTUnwrap(source.activeID)
        c.appendWorkspace(
            WorkspaceController(
                id: c.mintWorkspaceID(), isConfigured: false, name: "remote", folder: URL(fileURLWithPath: "/srv"),
                firstTab: c.mintTabID(), machineID: "air"))
        func code(_ args: ControlArgs) throws -> ControlErrorCode? {
            guard case .failure(let error) = try move(c, args) else { return nil }
            return error.code
        }

        XCTAssertEqual(try code(ControlArgs(workspace: "remote", tab: address(moved, in: c))), .refused)
        XCTAssertEqual(try code(ControlArgs(workspace: "api", tab: address(moved, in: c))), .refused)
        XCTAssertEqual(try code(ControlArgs(tab: address(moved, in: c), step: -1)), .refused)
        XCTAssertEqual(source.tabIDs, [moved])
    }
}
