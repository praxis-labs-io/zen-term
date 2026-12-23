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

    // Another Mac's document, changed from what the windows show. Addresses are read before it applies, as a rebuilt
    // surface has none yet.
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
        c.handle(.splitVertical)
        let pane = try XCTUnwrap(c.controller(from)?.paneHandles.last)
        let id = try XCTUnwrap(pane.surfaceID)
        c.handle(.newTab)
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

    func test_anotherMacsMoveThatLeftANewShell_keepsTheTabAndItsDrawer() throws {
        let c = makeWindow()
        let from = try XCTUnwrap(c.activeWorkspace.activeID)
        let pane = try XCTUnwrap(c.controller(from)?.paneHandles.first)
        c.handle(.toggleBottomDrawer)
        let drawer = try XCTUnwrap(c.controller(from)?.drawerHandle(.bottom)?.surface as? RecordingSurface)
        drawer.isBusy = true
        c.handle(.newTab)
        let to = try XCTUnwrap(c.activeWorkspace.activeID)

        try applyDocument { workspaces in
            let moved = workspaces[0].tabs[0].panes.terminals[0]
            workspaces[0].tabs[0].panes = .leaf(LayoutDocument.Terminal(cwd: "/tmp"))
            workspaces[0].tabs[1].panes = Self.row(workspaces[0].tabs[1].panes, moved)
        }

        let arrived = try XCTUnwrap(c.pane(token: pane.token))
        XCTAssertEqual(arrived.tab, to)
        XCTAssertTrue(arrived.pane.surface === pane.surface)
        XCTAssertEqual(c.controller(from)?.tiledFrames.count, 1)
        XCTAssertNotNil(c.controller(from)?.drawerHandle(.bottom))
        XCTAssertFalse(drawer.terminated)
        XCTAssertTrue(spawned.allSatisfy { !$0.terminated })
    }

    func test_anotherMacsSwapWithAnotherTabsDrawer_keepsBothSurfacesAndTheirWaits() throws {
        let c = makeWindow()
        let from = try XCTUnwrap(c.activeWorkspace.activeID)
        let pane = try XCTUnwrap(c.controller(from)?.paneHandles.first)
        c.handle(.newTab)
        let to = try XCTUnwrap(c.activeWorkspace.activeID)
        c.handle(.toggleRightDrawer)
        let drawer = try XCTUnwrap(c.controller(to)?.drawerHandle(.right))
        let id = try XCTUnwrap(pane.surfaceID)
        ask(id, in: c)
        let started = spawned.count

        try applyDocument { workspaces in
            let moved = workspaces[0].tabs[0].panes.terminals[0]
            let displaced = try XCTUnwrap(workspaces[0].tabs[1].drawers.right)
            workspaces[0].tabs[0].panes = .leaf(displaced)
            workspaces[0].tabs[1].drawers.right = moved
        }

        XCTAssertTrue(c.controller(to)?.drawerHandle(.right)?.surface === pane.surface)
        XCTAssertEqual(c.controller(to)?.drawerHandle(.right)?.token, pane.token)
        XCTAssertEqual(c.controller(from)?.paneHandles.map(\.token), [drawer.token])
        XCTAssertEqual(c.attentionCoordinator.registeredTab(for: id), to)
        XCTAssertEqual(c.attentionCoordinator.agentListing(for: id)?.state, .waiting)
        XCTAssertEqual(spawned.count, started)
        XCTAssertTrue(spawned.allSatisfy { !$0.terminated })
        XCTAssertEqual(detached, [])
    }

    func test_anotherMacsSwapWithScratch_keepsBothSurfacesAndTheirTokens() throws {
        let c = makeWindow()
        let id = try XCTUnwrap(c.activeWorkspace.activeID)
        c.controller(id)?.split(.vertical)
        c.handle(.toggleToolFloat(ToolFloat.scratch.id))
        c.handle(.toggleToolFloat(ToolFloat.scratch.id))
        let moved = try XCTUnwrap(c.controller(id)?.paneHandles.last)
        let displaced = try XCTUnwrap(c.floats.scratch(in: id))

        try applyDocument { workspaces in
            let terminals = workspaces[0].tabs[0].panes.terminals
            let scratch = try XCTUnwrap(workspaces[0].tabs[0].scratch)
            workspaces[0].tabs[0].panes = Self.row(.leaf(terminals[0]), scratch)
            workspaces[0].tabs[0].scratch = terminals[1]
        }

        XCTAssertEqual(c.floats.scratch(in: id)?.token, moved.token)
        XCTAssertTrue(c.floats.scratch(in: id)?.surface === moved.surface)
        XCTAssertTrue(c.controller(id)?.paneHandles.last?.surface === displaced.surface)
        XCTAssertEqual(c.controller(id)?.paneHandles.last?.token, displaced.token)
        XCTAssertTrue(spawned.allSatisfy { !$0.terminated })
        XCTAssertEqual(detached, [])
    }

    func test_anotherMacsSwapWithAShownScratch_showsThePaneThatArrives() throws {
        let c = makeWindow()
        let id = try XCTUnwrap(c.activeWorkspace.activeID)
        c.controller(id)?.split(.vertical)
        c.handle(.toggleToolFloat(ToolFloat.scratch.id))
        let moved = try XCTUnwrap(c.controller(id)?.paneHandles.last)

        try applyDocument { workspaces in
            let terminals = workspaces[0].tabs[0].panes.terminals
            let scratch = try XCTUnwrap(workspaces[0].tabs[0].scratch)
            workspaces[0].tabs[0].panes = Self.row(.leaf(terminals[0]), scratch)
            workspaces[0].tabs[0].scratch = terminals[1]
        }

        XCTAssertTrue(c.floats.shownSurface === moved.surface)
    }

    func test_aScratchWithNoAddress_orOneTheLayoutAlsoLists_startsNothingHere() throws {
        let c = makeWindow()
        let id = try XCTUnwrap(c.activeWorkspace.activeID)

        try applyDocument { $0[0].tabs[0].scratch = LayoutDocument.Terminal(cwd: "/tmp") }
        XCTAssertNil(c.floats.scratch(in: id))

        try applyDocument { $0[0].tabs[0].scratch = $0[0].tabs[0].panes.terminals[0] }
        XCTAssertNil(c.floats.scratch(in: id))
        XCTAssertEqual(spawned.count, 1)
    }

    func test_aSecondScratchFoundForATab_joinsTheEndOfItsLayout() throws {
        let c = makeWindow()
        let id = try XCTUnwrap(c.activeWorkspace.activeID)
        c.handle(.toggleToolFloat(ToolFloat.scratch.id))
        c.handle(.toggleToolFloat(ToolFloat.scratch.id))
        spawned.last?.hasTakenInput = true
        let own = try XCTUnwrap(c.floats.scratch(in: id)?.token)
        let key = try XCTUnwrap(c.controller(id)?.key)
        let found = LiveTerminal(address: "t99", cwd: "/tmp", labels: [ServerLabel.pane: "9099"])

        XCTAssertTrue(c.adoptScratch(found, forTab: key))

        XCTAssertEqual(c.floats.scratch(in: id)?.token, own)
        XCTAssertEqual(c.controller(id)?.paneHandles.map(\.token).last, 9099)
        XCTAssertTrue(spawned.allSatisfy { !$0.terminated })
    }

    func test_aRestoredTab_putsThePaneItsScratchHeldBackInScratch() throws {
        let c = makeWindow()
        let scratch = LayoutDocument.Terminal(
            cwd: "/tmp", terminal: "t77", record: PaneRecord(name: "notes", labelsPending: true))
        let running = LiveTerminal(
            address: "t77", cwd: "/tmp",
            labels: ServerLabel.forTool(tab: nil, workspace: nil).merging([ServerLabel.pane: "9077"]) { $1 })

        let key = UUID()
        try applyDocument(running: [running]) { workspaces in
            workspaces[0].tabs.append(
                LayoutDocument.Tab(
                    key: key, name: nil, panes: .leaf(LayoutDocument.Terminal(cwd: "/tmp")),
                    drawers: LayoutDocument.Drawers(), scratch: scratch, floats: []))
        }

        let id = try XCTUnwrap(c.allTabIDs.first { c.controller($0)?.key == key })
        XCTAssertEqual(c.floats.scratch(in: id)?.token, 9077)
        XCTAssertEqual(c.floats.scratch(in: id)?.record.name, "notes")
        XCTAssertFalse(c.floats.isOpen)
    }

    func test_anotherMacsPageMoveIntoScratch_keepsThePage_andATabItOpensRestoresItsOwn() throws {
        let c = makeWindow()
        let id = try XCTUnwrap(c.activeWorkspace.activeID)
        let anchor = try XCTUnwrap(c.controller(id)?.focusedPaneToken)
        let token = try XCTUnwrap(
            c.openPage(PageLaunch(address: "about:blank"), beside: anchor, in: id, toward: .right, cwd: nil))
        let page = try XCTUnwrap(c.page(token: token)?.page.page)
        let key = UUID()

        try applyDocument { workspaces in
            let terminals = workspaces[0].tabs[0].panes.terminals
            workspaces[0].tabs[0].panes = .leaf(terminals[0])
            workspaces[0].tabs[0].scratch = terminals[1]
            workspaces[0].tabs.append(
                LayoutDocument.Tab(
                    key: key, name: nil, panes: .leaf(LayoutDocument.Terminal(cwd: "/tmp")),
                    drawers: LayoutDocument.Drawers(),
                    scratch: LayoutDocument.Terminal(
                        cwd: "/tmp", page: LayoutDocument.Page(url: "about:blank", token: 9088)),
                    floats: []))
        }

        XCTAssertEqual(c.floats.scratch(in: id)?.token, token)
        XCTAssertTrue(c.floats.scratch(in: id)?.page === page)
        XCTAssertTrue(page.delegate === c.controller(id), "a hidden Scratch's page reports to no one")
        let opened = try XCTUnwrap(c.allTabIDs.first { c.controller($0)?.key == key })
        XCTAssertEqual(c.floats.scratch(in: opened)?.token, 9088)
        XCTAssertNotNil(c.floats.scratch(in: opened)?.page)
    }

    func test_anotherMacsPageMoveBetweenOpenTabs_keepsThePage() throws {
        let c = makeWindow()
        let from = try XCTUnwrap(c.activeWorkspace.activeID)
        let anchor = try XCTUnwrap(c.controller(from)?.focusedPaneToken)
        let token = try XCTUnwrap(
            c.openPage(PageLaunch(address: "about:blank"), beside: anchor, in: from, toward: .right, cwd: nil))
        let page = try XCTUnwrap(c.page(token: token)?.page.page)
        c.handle(.newTab)
        let to = try XCTUnwrap(c.activeWorkspace.activeID)

        try applyDocument { workspaces in
            let terminals = workspaces[0].tabs[0].panes.terminals
            workspaces[0].tabs[0].panes = .leaf(terminals[0])
            workspaces[0].tabs[1].panes = Self.row(workspaces[0].tabs[1].panes, terminals[1])
        }

        let arrived = try XCTUnwrap(c.page(token: token))
        XCTAssertEqual(arrived.tab, to)
        XCTAssertTrue(arrived.page.page === page)
    }

    func test_anotherMacsPaneMoveToATabNotOpenHere_arrivesLive_andTheTabItEmptiedGoes() throws {
        let c = makeWindow()
        c.handle(.newTab)
        let from = try XCTUnwrap(c.activeWorkspace.activeID)
        let pane = try XCTUnwrap(c.controller(from)?.paneHandles.first)
        let started = spawned.count
        let added = UUID()

        try applyDocument { workspaces in
            workspaces[0].tabs[1].key = added
        }

        let arrived = try XCTUnwrap(c.pane(token: pane.token))
        XCTAssertEqual(c.controller(arrived.tab)?.key, added)
        XCTAssertTrue(arrived.pane.surface === pane.surface)
        XCTAssertEqual(pane.surfaceID.flatMap(c.attentionCoordinator.registeredTab), arrived.tab)
        XCTAssertNil(c.controller(from))
        XCTAssertEqual(c.activeWorkspace.tabIDs.count, 2)
        XCTAssertEqual(spawned.count, started)
        XCTAssertTrue(spawned.allSatisfy { !$0.terminated })
        XCTAssertEqual(detached, [])
    }

    func test_aTabWhoseEveryPaneMovedOut_isFilledWithTheDocumentsPanes() throws {
        let c = makeWindow()
        let from = try XCTUnwrap(c.activeWorkspace.activeID)
        let pane = try XCTUnwrap(c.controller(from)?.paneHandles.first)
        c.handle(.newTab)
        let started = spawned.count

        try applyDocument { workspaces in
            workspaces[0].tabs[1].panes = Self.row(
                workspaces[0].tabs[1].panes, workspaces[0].tabs[0].panes.terminals[0])
            workspaces[0].tabs[0].panes = .leaf(LayoutDocument.Terminal(cwd: "/tmp"))
        }

        let filled = try XCTUnwrap(c.controller(from))
        XCTAssertEqual(filled.paneHandles.count, 1)
        XCTAssertNotEqual(filled.paneHandles.first?.token, pane.token)
        XCTAssertNotEqual(c.pane(token: pane.token)?.tab, from)
        XCTAssertEqual(spawned.count, started + 1)
        XCTAssertTrue(spawned.allSatisfy { !$0.terminated })
    }

    func test_anotherMacsDock_keepsTheShownFloatsSurface_andHidesItsFloat() throws {
        let c = makeWindow()
        let tab = try XCTUnwrap(c.activeWorkspace.activeID)
        let token = try XCTUnwrap(c.openFloatPane(in: tab, running: nil, cwd: nil))
        let float = try XCTUnwrap(c.pane(token: token)?.pane)
        c.focus(try XCTUnwrap(float.surfaceID), in: tab)
        XCTAssertTrue(c.floats.isOpen)

        try applyDocument { workspaces in
            let docked = workspaces[0].tabs[0].floats.removeLast().pane
            workspaces[0].tabs[0].panes = Self.row(workspaces[0].tabs[0].panes, docked)
        }

        let docked = try XCTUnwrap(c.pane(token: token)?.pane)
        XCTAssertEqual(docked.location, .tree)
        XCTAssertTrue(docked.surface === float.surface)
        XCTAssertFalse(c.floats.isOpen)
        XCTAssertTrue(spawned.allSatisfy { !$0.terminated })
        XCTAssertEqual(detached, [])
    }

    func test_aPaneAMergeLeftInTwoTabs_staysInTheTabThatHasItOpen() throws {
        let c = makeWindow()
        c.handle(.newTab)
        let open = try XCTUnwrap(c.activeWorkspace.activeID)
        let pane = try XCTUnwrap(c.controller(open)?.paneHandles.first)

        try applyDocument { workspaces in
            workspaces[0].tabs[0].panes = Self.row(
                workspaces[0].tabs[0].panes, workspaces[0].tabs[1].panes.terminals[0])
        }

        let kept = try XCTUnwrap(c.pane(token: pane.token))
        XCTAssertEqual(kept.tab, open)
        XCTAssertTrue(kept.pane.surface === pane.surface)
        XCTAssertTrue(spawned.allSatisfy { !$0.terminated })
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
        c.handle(.toggleBottomDrawer)
        c.handle(.toggleToolFloat(ToolFloat.scratch.id))
        c.handle(.toggleToolFloat(ToolFloat.scratch.id))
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
        first.handle(.newTab)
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

    func test_aPaneListedInTabsOfTwoWindows_staysLiveInTheWindowThatHasIt() throws {
        let (first, second) = (makeWindow(), makeWindow())
        second.handle(.splitVertical)
        let pane = try XCTUnwrap(second.allTabControllers.first?.paneHandles.last)
        second.handle(.newTab)
        let to = try XCTUnwrap(second.activeWorkspace.activeID)

        try applyDocument { workspaces in
            let terminals = workspaces[1].tabs[0].panes.terminals
            workspaces[1].tabs[0].panes = .leaf(terminals[0])
            workspaces[1].tabs[1].panes = Self.row(workspaces[1].tabs[1].panes, terminals[1])
            workspaces[0].tabs[0].panes = Self.row(workspaces[0].tabs[0].panes, terminals[1])
            workspaces.reverse()
        }

        XCTAssertNil(first.pane(token: pane.token))
        XCTAssertEqual(second.pane(token: pane.token)?.tab, to)
        XCTAssertTrue(second.pane(token: pane.token)?.pane.surface === pane.surface)
    }

    func test_anAgentsPageStaysOpen_whenItsTabMovesToAnotherWindow() throws {
        let (first, second) = (makeWindow(), makeWindow())
        first.handle(.newTab)
        let tab = try XCTUnwrap(first.activeWorkspace.activeID)
        let agent = try XCTUnwrap(first.controller(tab)?.focusedPaneToken)
        let page = try XCTUnwrap(
            first.openPage(
                PageLaunch(address: "about:blank", record: PaneRecord(name: "spec", parent: agent)), beside: agent,
                in: tab, toward: .right, cwd: nil))

        try applyDocument { $0[1].tabs.append($0[0].tabs.removeLast()) }
        drainMainQueue()

        XCTAssertNotNil(second.pane(token: agent))
        XCTAssertEqual(second.page(token: page)?.page.record.parent, agent)
    }

    func test_anotherMacsPaneMoveBetweenTwoWindows_keepsItsToken() throws {
        let (first, second) = (makeWindow(), makeWindow())
        first.handle(.splitVertical)
        let pane = try XCTUnwrap(first.allTabControllers.first?.paneHandles.last)

        try applyDocument { workspaces in
            let terminals = workspaces[0].tabs[0].panes.terminals
            workspaces[0].tabs[0].panes = .leaf(terminals[0])
            workspaces[1].tabs[0].panes = Self.row(workspaces[1].tabs[0].panes, terminals[1])
        }

        XCTAssertNil(first.pane(token: pane.token))
        XCTAssertEqual(second.pane(token: pane.token)?.pane.location, .tree)
        XCTAssertEqual(detached, pane.surface.map { [ObjectIdentifier($0)] })
    }
}
