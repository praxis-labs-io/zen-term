import AppKit
import ControlProtocol
import LayoutKit
import ServerKit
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
        c.handle(.command(.newTab))
        let source = try XCTUnwrap(c.workspaces.first { $0.name == "api" })
        let moved = try XCTUnwrap(source.activeID)
        let tab = try XCTUnwrap(source.controller(moved))
        c.handle(.command(.toggleBottomDrawer))
        c.handle(.toggleFloat(ToolFloat.scratch.id))
        c.handle(.toggleFloat(ToolFloat.scratch.id))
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

    nonisolated private struct HeldPane: Equatable {
        let token: Int
        let location: String
        let surface: ObjectIdentifier?
        let name: String?
        let parent: Int?

        @MainActor init(_ pane: PaneHandle) {
            token = pane.token
            location = String(describing: pane.location)
            surface = pane.surface.map { ObjectIdentifier($0) }
            name = pane.record.name
            parent = pane.record.parent
        }
    }

    func test_anotherMacsTabMove_keepsTheOpenTabsPanes_whenTheTargetIsListedBeforeTheSource() throws {
        let c = makeWindow()
        let source = try XCTUnwrap(c.workspaces.last)
        let target = try XCTUnwrap(c.workspaces.first)
        c.reveal(try XCTUnwrap(source.activeID))
        c.handle(.command(.newTab))
        let moved = try XCTUnwrap(source.activeID)
        let tab = try XCTUnwrap(source.controller(moved))
        tab.split(.vertical)
        c.handle(.command(.toggleBottomDrawer))
        c.handle(.toggleFloat(ToolFloat.scratch.id))
        c.handle(.toggleFloat(ToolFloat.scratch.id))
        let agent = try XCTUnwrap(tab.paneHandles.first { $0.location == .tree }).token
        let float = try XCTUnwrap(c.openFloatPane(in: moved, running: nil, cwd: nil))
        tab.updateRecord(pane: float) {
            $0.name = "helper"
            $0.parent = agent
        }
        let panes = c.controlCoordinator.panes(in: moved, of: tab)
        let before = panes.map(HeldPane.init)
        XCTAssertEqual(
            panes.map { String(describing: $0.location) },
            ["tree", "tree", "drawer(ZenTerm.DrawerEdge.bottom)", "float", "scratch"])
        let scratch = try XCTUnwrap(c.floats.scratch(in: moved)).token
        let started = spawned.count
        let addresses = Dictionary(
            uniqueKeysWithValues: spawned.enumerated().map { (ObjectIdentifier($1), "t\($0 + 1)") })
        let address = { (surface: TerminalSurface) in addresses[ObjectIdentifier(surface)] }
        let live = panes.compactMap { pane in
            pane.surface.flatMap(address).map {
                LiveTerminal(address: $0, cwd: "/tmp", labels: [ServerLabel.pane: String(pane.token)])
            }
        }
        var workspaces = c.layout(address: address)
        let from = try XCTUnwrap(workspaces.firstIndex { $0.key == source.key })
        let to = try XCTUnwrap(workspaces.firstIndex { $0.key == target.key })
        let index = try XCTUnwrap(workspaces[from].tabs.firstIndex { $0.key == tab.key })
        workspaces[to].tabs.append(workspaces[from].tabs.remove(at: index))
        let stored = try LayoutDocument.decode(LayoutDocument(workspaces: workspaces).encoded())
        let gaining = LayoutRestore(
            document: LayoutDocument(workspaces: [stored.workspaces[to]]), live: live, views: [], configs: [],
            repoRoot: { _ in nil }
        ).windows.flatMap(\.workspaces)
        var detached: [ObjectIdentifier] = []

        IncomingLayout(
            workspaces: stored.workspaces, machine: nil,
            gaining: Dictionary(uniqueKeysWithValues: gaining.map { ($0.layout.key, $0) }), address: address,
            detach: { detached += $0.map { ObjectIdentifier($0) } }
        ).apply(to: [c], openingIn: c)

        XCTAssertFalse(source.controllers.contains { $0.key == tab.key }, "the source still has the tab")
        XCTAssertEqual(target.controllers.filter { $0.key == tab.key }.count, 1)
        let arrived = try XCTUnwrap(target.tabIDs.first { target.controller($0)?.key == tab.key })
        let after = c.controlCoordinator.panes(in: arrived, of: target.controller(arrived))
        XCTAssertEqual(after.map(\.token), before.map(\.token), "a pane lost its token")
        XCTAssertEqual(after.map(HeldPane.init), before, "a pane lost its place, its surface, its name or its parent")
        XCTAssertEqual(c.floats.scratch(in: arrived)?.token, scratch, "the tab lost its Scratch")
        XCTAssertEqual(detached, [], "a surface was detached")
        XCTAssertEqual(spawned.filter(\.terminated).count, 0, "a surface was ended")
        XCTAssertEqual(spawned.count, started, "a surface was made again")
    }
}
