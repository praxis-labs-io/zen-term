import AppKit
import LayoutKit
import ServerKit
import TabKit
import TerminalKit
import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class IncomingLayoutMoveTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var windows: [WindowController] = []
    private var spawned: [RecordingSurface] = []
    private var detached: [ObjectIdentifier] = []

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
        for window in windows {
            window.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            AttentionCenter.shared.forget(windowID: window.windowID)
        }
        windows = []
        spawned = []
        TerminalSurfaceFactory.makeOverride = originalOverride
        try super.tearDownWithError()
    }

    private func makeWindow() -> WindowController {
        let c = WindowController(contentRect: NSRect(x: 0, y: 0, width: 1600, height: 900), initialCWD: nil)
        c.appWindows = { [weak self] in self?.windows ?? [] }
        c.mountAndStart()
        windows.append(c)
        c.window.contentView?.layoutSubtreeIfNeeded()
        return c
    }

    private func panes(in c: WindowController) -> [PaneHandle] {
        c.allTabIDs.flatMap { c.controlCoordinator.panes(in: $0, of: c.controller($0)) }
    }

    private func applyDocument(
        opening opened: UUID? = nil, in target: WindowController? = nil, running: [LiveTerminal] = [],
        _ change: (inout [LayoutDocument.Workspace]) throws -> Void
    ) throws {
        let known = Dictionary(
            uniqueKeysWithValues: spawned.enumerated().map { (ObjectIdentifier($1), "t\($0 + 1)") })
        let address = { (surface: TerminalSurface) in known[ObjectIdentifier(surface)] }
        let live = windows.flatMap(panes).compactMap { pane in
            pane.surface.flatMap(address).map {
                LiveTerminal(address: $0, cwd: "/tmp", labels: [ServerLabel.pane: String(pane.token)])
            }
        }
        var workspaces = windows.flatMap { $0.layout(address: address) }
        try change(&workspaces)
        let document = try LayoutDocument.decode(LayoutDocument(workspaces: workspaces).encoded())
        let restored = LayoutRestore(
            document: document, live: live + running, views: [], configs: [], repoRoot: { _ in nil }
        ).windows.flatMap(\.workspaces)
        IncomingLayout(
            workspaces: document.workspaces, machine: nil, opening: restored.filter { $0.layout.key == opened },
            gaining: Dictionary(uniqueKeysWithValues: restored.map { ($0.layout.key, $0) }), address: address,
            detach: { [weak self] in self?.detached += $0.map { ObjectIdentifier($0) } }
        ).apply(to: windows, openingIn: target ?? windows.first)
    }

    private static func row(_ a: LayoutDocument.Pane, _ b: LayoutDocument.Terminal) -> LayoutDocument.Pane {
        .split(axis: .vertical, ratio: 0.5, a: a, b: .leaf(b))
    }

    private func ask(_ surface: SurfaceID, in c: WindowController) {
        c.attentionCoordinator.programLaunched(surface, "claude")
        c.attentionCoordinator.programStatusChanged(
            surface: surface, status: TerminalProgramStatus(state: .blocked(.permission), app: "claude-code"))
        drainMainQueue()
    }

    func test_anotherMacsPaneMoveBetweenOpenTabs_keepsItsSurfaceItsTokenAndItsWait() throws {
        let c = makeWindow()
        let from = try XCTUnwrap(c.activeWorkspace.activeID)
        c.handle(.command(.splitVertical))
        let pane = try XCTUnwrap(c.controller(from)?.paneHandles.last)
        let id = try XCTUnwrap(pane.surfaceID)
        c.handle(.command(.newTab))
        let to = try XCTUnwrap(c.activeWorkspace.activeID)
        ask(id, in: c)
        XCTAssertEqual(c.attentionCoordinator.agentListing(for: id)?.state, .waiting)
        let started = spawned.count

        try applyDocument { workspaces in
            let terminals = workspaces[0].tabs[0].panes.terminals
            workspaces[0].tabs[0].panes = .leaf(terminals[0])
            workspaces[0].tabs[1].panes = Self.row(workspaces[0].tabs[1].panes, terminals[1])
        }

        let arrived = try XCTUnwrap(c.pane(token: pane.token))
        XCTAssertEqual(arrived.tab, to)
        XCTAssertTrue(arrived.pane.surface === pane.surface)
        XCTAssertEqual(arrived.pane.surfaceID, id)
        XCTAssertEqual(c.attentionCoordinator.registeredTab(for: id), to)
        XCTAssertEqual(c.attentionCoordinator.agentListing(for: id)?.state, .waiting)
        XCTAssertEqual(c.controller(from)?.tiledFrames.count, 1)
        XCTAssertEqual(spawned.count, started)
        XCTAssertTrue(spawned.allSatisfy { !$0.terminated })
        XCTAssertEqual(detached, [])
    }

    private struct MovedTab {
        let key: UUID
        let tokens: [Int]
        let locations: [String]
        let scratch: Int
        let surfaces: [ObjectIdentifier]
    }

    private func fillTab(in c: WindowController) throws -> MovedTab {
        let id = try XCTUnwrap(c.activeWorkspace.activeID)
        let tab = try XCTUnwrap(c.controller(id))
        tab.split(.vertical)
        c.handle(.command(.toggleBottomDrawer))
        c.handle(.toggleFloat(ToolFloat.scratch.id))
        c.handle(.toggleFloat(ToolFloat.scratch.id))
        XCTAssertNotNil(c.openFloatPane(in: id, running: nil, cwd: nil))
        let panes = c.controlCoordinator.panes(in: id, of: tab)
        return MovedTab(
            key: tab.key, tokens: panes.map(\.token), locations: panes.map { String(describing: $0.location) },
            scratch: try XCTUnwrap(c.floats.scratch(in: id)).token,
            surfaces: panes.compactMap(\.surface).map { ObjectIdentifier($0) })
    }

    private func assertHolds(_ moved: MovedTab, _ c: WindowController) throws {
        let id = try XCTUnwrap(c.allTabIDs.first { c.controller($0)?.key == moved.key })
        let panes = c.controlCoordinator.panes(in: id, of: c.controller(id))
        XCTAssertEqual(panes.map(\.token), moved.tokens, "a pane lost its token")
        XCTAssertEqual(panes.map { String(describing: $0.location) }, moved.locations)
        XCTAssertEqual(c.floats.scratch(in: id)?.token, moved.scratch, "the tab lost its Scratch")
        let ended = spawned.filter(\.terminated).map { ObjectIdentifier($0) }
        XCTAssertEqual(Set(ended), Set(moved.surfaces))
        XCTAssertTrue(ended.allSatisfy(detached.contains), "a terminal ended with its surface")
    }

    func test_anotherMacsTabMoveBetweenTwoWindows_keepsEachPanesTokenAndItsScratch() throws {
        let (first, second) = (makeWindow(), makeWindow())
        first.handle(.command(.newTab))
        let moved = try fillTab(in: first)

        try applyDocument { $0[1].tabs.append($0[0].tabs.removeLast()) }

        XCTAssertFalse(first.allTabControllers.contains { $0.key == moved.key })
        XCTAssertEqual(first.allTabIDs.count, 1)
        try assertHolds(moved, second)
    }

    func test_aWindowThatLosesItsLastTab_closesOnlyOnceTheOtherWindowHoldsIt() throws {
        let (first, second) = (makeWindow(), makeWindow())
        let moved = try fillTab(in: first)
        var heldAtClose: Bool?
        let closing = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: first.window, queue: nil
        ) { _ in
            MainActor.assumeIsolated {
                heldAtClose = second.allTabControllers.contains { $0.key == moved.key }
            }
        }
        defer { NotificationCenter.default.removeObserver(closing) }

        try applyDocument { workspaces in
            let left = workspaces.removeFirst()
            workspaces[0].tabs += left.tabs
        }

        XCTAssertEqual(heldAtClose, true)
        try assertHolds(moved, second)
    }
}
