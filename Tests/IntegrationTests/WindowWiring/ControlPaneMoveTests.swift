import AppKit
import ControlProtocol
import TabKit
import TerminalKit
import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm
@testable import zen

extension ControlReply {
    fileprivate var refusalMessage: String? {
        guard case .failure(let error) = self else { return nil }
        return error.message
    }
}

@MainActor
final class ControlPaneMoveTests: WindowTestCase {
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
        let c = WindowController(contentRect: NSRect(x: 0, y: 0, width: 1600, height: 900), initialCWD: nil)
        c.mountAndStart()
        controller = c
        c.workspacesCoordinator.openWorkspace(
            Workspace(title: "api", path: URL(fileURLWithPath: "/tmp"), tabs: [], env: [:]))
        c.window.contentView?.layoutSubtreeIfNeeded()
        return c
    }

    private func move(_ c: WindowController, _ args: ControlArgs) throws -> ControlReply {
        var reply: ControlReply?
        ControlResponder(windows: { [c] }, keyWindow: { c }).respond(
            to: ControlRequest(id: 1, cmd: .paneMove, args: args)
        ) { reply = $0 }
        return try XCTUnwrap(reply)
    }

    private func code(_ c: WindowController, _ args: ControlArgs) throws -> ControlErrorCode? {
        guard case .failure(let error) = try move(c, args) else { return nil }
        return error.code
    }

    private func address(_ tab: TabID, in c: WindowController) -> String {
        ControlAddress.tab(window: c.windowID, tab: tab.raw)
    }

    private func api(in c: WindowController) throws -> WorkspaceController {
        try XCTUnwrap(c.workspaces.first { $0.name == "api" })
    }

    private func home(in c: WindowController) throws -> WorkspaceController {
        try XCTUnwrap(c.workspaces.first { $0.name != "api" })
    }

    private func tiled(_ tab: TabController?) -> [Int] { tab?.tiledFrames.map(\.token) ?? [] }

    func test_aPaneMovedToAnotherTab_keepsItsSurfaceAndAttention_andTheUserStaysWhereTheyWere() throws {
        let c = makeWindow()
        let source = try api(in: c)
        let from = try XCTUnwrap(source.activeID)
        c.handle(.splitVertical)
        c.handle(.newTab)
        let to = try XCTUnwrap(source.activeID)
        let pane = try XCTUnwrap(c.controller(from)?.paneHandles.last)
        let surface = try XCTUnwrap(pane.surfaceID)
        let before = tiled(c.controller(to))

        let reply = try move(c, ControlArgs(tab: address(to, in: c), pane: .token(pane.token)))

        let layout = try XCTUnwrap(try reply.get() as? PaneLayoutResult)
        XCTAssertEqual(layout.tab, address(to, in: c))
        XCTAssertEqual(layout.panes.map(\.pane), before + [pane.token])
        XCTAssertEqual(tiled(c.controller(from)).count, 1)
        let arrived = try XCTUnwrap(c.pane(token: pane.token))
        XCTAssertEqual(arrived.tab, to)
        XCTAssertTrue(arrived.pane.surface === pane.surface)
        XCTAssertEqual(arrived.pane.surfaceID, surface)
        XCTAssertEqual(c.attentionCoordinator.registeredTab(for: surface), to)
        XCTAssertTrue(spawned.allSatisfy { !$0.terminated })
        XCTAssertEqual(spawned.count, 4)
        XCTAssertEqual(source.activeID, to)
    }

    func test_aPaneMovedToANewTab_staysBehindWithoutFocus_andShowsWithIt() throws {
        let c = makeWindow()
        let source = try api(in: c)
        let from = try XCTUnwrap(source.activeID)
        c.handle(.splitVertical)
        c.handle(.splitHorizontal)
        let panes = tiled(c.controller(from))

        _ = try move(c, ControlArgs(pane: .token(panes[1]), newTab: true)).get()

        XCTAssertEqual(source.tabIDs.count, 2)
        XCTAssertEqual(source.activeID, from)
        let behind = try XCTUnwrap(source.tabIDs.last)
        XCTAssertEqual(tiled(c.controller(behind)), [panes[1]])
        XCTAssertNil(c.controller(behind)?.recipeTab)

        _ = try move(c, ControlArgs(focus: true, pane: .token(panes[2]), newTab: true)).get()

        let shown = try XCTUnwrap(source.activeID)
        XCTAssertEqual(source.tabIDs.count, 3)
        XCTAssertEqual(tiled(c.controller(shown)), [panes[2]])
        XCTAssertNotNil(c.controller(shown)?.view.superview)
        XCTAssertEqual(c.controller(shown)?.focusedPaneToken, panes[2])
        XCTAssertEqual(spawned.count, 4)
        XCTAssertTrue(spawned.allSatisfy { !$0.terminated })
    }

    func test_theLastPaneOutClosesItsTab_andTheLastTabOutClosesItsWorkspace() throws {
        let c = makeWindow()
        let source = try api(in: c)
        let target = try home(in: c)
        let first = try XCTUnwrap(source.activeID)
        c.handle(.newTab)
        let second = try XCTUnwrap(source.activeID)
        let (a, b) = (try XCTUnwrap(tiled(c.controller(first)).first), try XCTUnwrap(tiled(c.controller(second)).first))
        let landing = try XCTUnwrap(target.activeID)

        _ = try move(c, ControlArgs(tab: address(landing, in: c), pane: .token(b))).get()

        XCTAssertEqual(source.tabIDs, [first])
        XCTAssertEqual(c.workspaces.count, 2)
        XCTAssertNotNil(source.activeController?.view.superview)

        _ = try move(c, ControlArgs(workspace: target.name, pane: .token(a), newTab: true)).get()

        XCTAssertEqual(c.workspaces.map(\.id), [target.id])
        XCTAssertEqual(c.activeWorkspaceID, target.id)
        XCTAssertEqual(target.tabIDs.count, 2)
        XCTAssertEqual(c.pane(token: a)?.tab, target.tabIDs.last)
        XCTAssertEqual(c.pane(token: b)?.tab, landing)
        XCTAssertTrue(spawned.allSatisfy { !$0.terminated })
    }

    func test_aMoveToAnotherMachine_orItsOwnTab_isRefusedWithItsCode() throws {
        let c = makeWindow()
        let source = try api(in: c)
        let tab = try XCTUnwrap(source.activeID)
        let pane = try XCTUnwrap(tiled(c.controller(tab)).first)
        let remoteTab = c.mintTabID()
        let remote = WorkspaceController(
            id: c.mintWorkspaceID(), isConfigured: false, name: "remote", folder: URL(fileURLWithPath: "/srv"),
            firstTab: remoteTab, machineID: "air")
        c.appendWorkspace(remote)
        c.installController(id: remoteTab, in: remote, cwd: nil, config: nil)
        c.handle(.toggleBottomDrawer)
        let drawer = try XCTUnwrap(c.controller(tab)?.drawerHandle(.bottom)?.token)

        XCTAssertEqual(try code(c, ControlArgs(workspace: "remote", pane: .token(pane), newTab: true)), .refused)
        XCTAssertEqual(try code(c, ControlArgs(tab: address(remoteTab, in: c), pane: .token(pane))), .refused)
        XCTAssertEqual(try code(c, ControlArgs(tab: address(tab, in: c), pane: .token(pane))), .refused)
        XCTAssertEqual(try code(c, ControlArgs(pane: .token(pane), newTab: true)), .refused)
        XCTAssertEqual(try code(c, ControlArgs(workspace: "remote", pane: .token(drawer), newTab: true)), .refused)
        XCTAssertEqual(try code(c, ControlArgs(tab: "w\(c.windowID).t999", pane: .token(pane))), .notFound)
        XCTAssertEqual(tiled(c.controller(tab)), [pane])
        XCTAssertEqual(source.tabIDs, [tab])
    }

    func test_zenMovesATabsLastPane_andTheTabKeepsItsRunningDrawerWithANewShell() throws {
        let c = makeWindow()
        let source = try api(in: c)
        let target = try XCTUnwrap(try home(in: c).activeID)
        let tab = try XCTUnwrap(source.activeID)
        let pane = try XCTUnwrap(tiled(c.controller(tab)).first)
        c.handle(.toggleBottomDrawer)
        let drawer = try XCTUnwrap(c.controller(tab)?.drawerHandle(.bottom)?.surface as? RecordingSurface)
        drawer.isBusy = true
        let started = spawned.count

        _ = try move(c, ControlArgs(tab: address(target, in: c), pane: .token(pane))).get()

        XCTAssertEqual(c.pane(token: pane)?.tab, target)
        XCTAssertEqual(source.tabIDs, [tab])
        XCTAssertEqual(tiled(c.controller(tab)).count, 1)
        XCTAssertNotEqual(tiled(c.controller(tab)).first, pane)
        XCTAssertEqual(spawned.count, started + 1)
        XCTAssertTrue(spawned.allSatisfy { !$0.terminated })
    }

    func test_aPersonsMoveToANewTabElsewhere_keepsATabWithARunningScratch_andAsksNothing() throws {
        let c = makeWindow()
        let source = try api(in: c)
        let target = try home(in: c)
        let tab = try XCTUnwrap(source.activeID)
        let pane = try XCTUnwrap(tiled(c.controller(tab)).first)
        c.handle(.toggleToolFloat(ToolFloat.scratch.id))
        c.handle(.toggleToolFloat(ToolFloat.scratch.id))
        let scratch = try XCTUnwrap(c.floats.scratch(in: tab)?.surface as? RecordingSurface)
        scratch.isBusy = true

        c.workspacesCoordinator.movePaneByHand(pane, to: .newTab(in: target.id))

        XCTAssertFalse(c.isConfirmOpen)
        XCTAssertEqual(c.pane(token: pane)?.tab, target.tabIDs.last)
        XCTAssertEqual(source.tabIDs, [tab])
        XCTAssertEqual(tiled(c.controller(tab)).count, 1)
        XCTAssertNotNil(c.floats.scratch(in: tab))
        XCTAssertTrue(spawned.allSatisfy { !$0.terminated })
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    func test_aMoveThatEmptiesATabWithOnlyThePaneAndItsFloatBusy_goesThrough() throws {
        let c = makeWindow()
        let source = try api(in: c)
        let target = try XCTUnwrap(try home(in: c).activeID)
        let pane = try XCTUnwrap(tiled(source.activeController).first)
        let float = try XCTUnwrap(source.activeController?.openFloatPane(running: nil, cwd: nil, in: .zero))
        source.activeController?.updateRecord(pane: float) { $0.parent = pane }
        for surface in spawned { surface.isBusy = true }

        _ = try move(c, ControlArgs(tab: address(target, in: c), pane: .token(pane))).get()

        XCTAssertEqual(c.pane(token: pane)?.tab, target)
    }

    func test_theCommandMovesTheFocusedPaneToANewTab_andShowsItThere() throws {
        let c = makeWindow()
        let source = try api(in: c)
        let from = try XCTUnwrap(source.activeID)
        c.handle(.splitVertical)
        let focused = try XCTUnwrap(c.controller(from)?.focusedPaneToken)

        c.handle(.movePaneToNewTab)

        let shown = try XCTUnwrap(source.activeID)
        XCTAssertNotEqual(shown, from)
        XCTAssertEqual(tiled(c.controller(shown)), [focused])
        XCTAssertEqual(tiled(c.controller(from)).count, 1)
        XCTAssertTrue(spawned.allSatisfy { !$0.terminated })
    }

    func test_aPaneSwapsWithAnotherTabsDrawer_andEachRefusalLeavesItInPlace() throws {
        let c = makeWindow()
        let source = try api(in: c)
        let to = try XCTUnwrap(source.activeID)
        c.handle(.toggleBottomDrawer)
        let displaced = try XCTUnwrap(c.controller(to)?.drawerHandle(.bottom))
        c.handle(.newTab)
        let from = try XCTUnwrap(source.activeID)
        let pane = try XCTUnwrap(c.controller(from)?.paneHandles.first)
        XCTAssertEqual(try code(c, ControlArgs(pane: .token(displaced.token), edge: .bottom)), .refused)

        _ = try move(c, ControlArgs(tab: address(to, in: c), pane: .token(pane.token), edge: .bottom)).get()

        XCTAssertEqual(source.tabIDs, [to, from])
        XCTAssertEqual(source.activeID, from)
        XCTAssertEqual(tiled(c.controller(from)), [displaced.token])
        XCTAssertEqual(c.controller(to)?.drawerHandle(.bottom)?.token, pane.token)
        XCTAssertEqual(pane.surfaceID.flatMap(c.attentionCoordinator.registeredTab), to)
        XCTAssertEqual(displaced.surfaceID.flatMap(c.attentionCoordinator.registeredTab), from)
        XCTAssertTrue(spawned.allSatisfy { !$0.terminated })
    }

    func test_theDrawerCommandMovesTheFocusedPaneIn_andTheLayoutCommandTakesItBack() throws {
        let c = makeWindow()
        let tab = try XCTUnwrap(try api(in: c).activeController)
        c.handle(.splitVertical)
        let pane = try XCTUnwrap(tab.focusedPaneToken)

        c.handle(.movePaneToDrawer(.right))

        XCTAssertEqual(tab.drawerHandle(.right)?.token, pane)
        XCTAssertEqual(tab.focusedPaneToken, pane)
        XCTAssertEqual(tiled(tab).count, 1)

        c.handle(.movePaneToDrawer(.right))

        XCTAssertEqual(tab.drawerHandle(.right)?.token, pane, "it is already there")

        c.handle(.movePaneToLayout)

        XCTAssertNil(tab.drawerHandle(.right))
        XCTAssertEqual(tiled(tab).last, pane)
        XCTAssertEqual(tab.focusedPaneToken, pane)
        XCTAssertTrue(spawned.allSatisfy { !$0.terminated })
    }

    func test_theScratchCommandMovesTheFocusedPaneIn_andTheLayoutCommandTakesItBack() throws {
        let c = makeWindow()
        let id = try XCTUnwrap(try api(in: c).activeID)
        let tab = try XCTUnwrap(c.controller(id))
        c.handle(.splitVertical)
        let pane = try XCTUnwrap(tab.focusedPaneToken)
        let surface = try XCTUnwrap(c.pane(token: pane)?.pane.surface)

        c.handle(.movePaneToScratch)

        XCTAssertEqual(c.floats.scratch(in: id)?.token, pane)
        XCTAssertTrue(c.floats.shownSurface === surface)
        XCTAssertEqual(tiled(tab).count, 1)

        c.handle(.movePaneToScratch)

        XCTAssertEqual(c.floats.scratch(in: id)?.token, pane, "it is already there")

        c.handle(.movePaneToLayout)

        XCTAssertNil(c.floats.scratch(in: id))
        XCTAssertFalse(c.floats.isOpen)
        XCTAssertEqual(tiled(tab).last, pane)
        XCTAssertEqual(tab.focusedPaneToken, pane)
        XCTAssertTrue(c.pane(token: pane)?.pane.surface === surface)
        XCTAssertTrue(spawned.allSatisfy { !$0.terminated })
    }

    func test_scratchsHeaderButtonMovesItsPaneToTheEndOfTheLayout() throws {
        let c = makeWindow()
        let id = try XCTUnwrap(try api(in: c).activeID)
        let tab = try XCTUnwrap(c.controller(id))
        c.handle(.splitVertical)
        let pane = try XCTUnwrap(tab.focusedPaneToken)
        let surface = try XCTUnwrap(c.pane(token: pane)?.pane.surface)
        c.handle(.movePaneToScratch)

        try pressMoveToLayout(in: c)

        XCTAssertNil(c.floats.scratch(in: id))
        XCTAssertFalse(c.floats.isOpen)
        XCTAssertEqual(tiled(tab).last, pane)
        XCTAssertEqual(tab.focusedPaneToken, pane)
        XCTAssertTrue(c.pane(token: pane)?.pane.surface === surface)
        XCTAssertTrue(spawned.allSatisfy { !$0.terminated })

        let page = try XCTUnwrap(
            c.openPage(PageLaunch(address: "about:blank"), beside: pane, in: id, toward: .right, cwd: nil))
        _ = try move(c, ControlArgs(pane: .token(page), scratch: true)).get()
        c.handle(.toggleToolFloat(ToolFloat.scratch.id))

        try pressMoveToLayout(in: c)

        XCTAssertNil(c.floats.scratch(in: id))
        XCTAssertEqual(tiled(tab).last, page)
        XCTAssertEqual(tab.focusedPaneToken, page)
    }

    func test_scratchsHeaderButtonPressedAfterScratchHid_movesNothing() throws {
        let c = makeWindow()
        let id = try XCTUnwrap(try api(in: c).activeID)
        let tab = try XCTUnwrap(c.controller(id))
        c.handle(.toggleBottomDrawer)
        let drawer = try XCTUnwrap(tab.drawerHandle(.bottom)?.token)

        c.controlCoordinator.floatHeaderPressed(.moveToLayout)

        XCTAssertEqual(tab.drawerHandle(.bottom)?.token, drawer)
        XCTAssertNil(c.floats.scratch(in: id))
    }

    func test_aTabsOnlyPaneGoesToAnEmptyDrawer_andANewShellTakesItsPlace() throws {
        let c = makeWindow()
        let tab = try XCTUnwrap(try api(in: c).activeController)
        let pane = try XCTUnwrap(tab.focusedPaneToken)
        let surface = try XCTUnwrap(c.pane(token: pane)?.pane.surface)
        let started = spawned.count

        c.handle(.movePaneToDrawer(.bottom))

        XCTAssertEqual(tab.drawerHandle(.bottom)?.token, pane)
        XCTAssertTrue(tab.drawerHandle(.bottom)?.surface === surface)
        XCTAssertEqual(tab.focusedPaneToken, pane)
        XCTAssertEqual(tiled(tab).count, 1)
        XCTAssertNotEqual(tiled(tab).first, pane)
        XCTAssertEqual(spawned.count, started + 1)
        XCTAssertTrue(spawned.allSatisfy { !$0.terminated })
    }

    func test_aTabsOnlyPaneGoesToAnEmptyScratch_andZenLeavesItHidden() throws {
        let c = makeWindow()
        let id = try XCTUnwrap(try api(in: c).activeID)
        let tab = try XCTUnwrap(c.controller(id))
        let pane = try XCTUnwrap(tab.focusedPaneToken)

        _ = try move(c, ControlArgs(pane: .token(pane), scratch: true)).get()

        XCTAssertFalse(c.floats.isOpen)
        XCTAssertEqual(c.floats.scratch(in: id)?.token, pane)
        let shell = try XCTUnwrap(tiled(tab).first)
        XCTAssertEqual(tiled(tab).count, 1)
        XCTAssertNotEqual(shell, pane)
        XCTAssertEqual(tab.focusedPaneToken, shell)
        XCTAssertTrue(spawned.allSatisfy { !$0.terminated })
    }

    private func pressMoveToLayout(in c: WindowController) throws {
        var views = [try XCTUnwrap(c.window.contentView)]
        while let view = views.popLast() {
            if let button = view as? IconButton,
                button.accessibilityLabel() == PaneHeader.Control.moveToLayout.label
            {
                return button.onClick()
            }
            views += view.subviews
        }
        XCTFail("no header button moves a pane to the tab layout")
    }

    func test_theScratchCommandOverTheLayout_swapsAHiddenScratchsPaneIntoTheFocusedPlace() throws {
        let c = makeWindow()
        let id = try XCTUnwrap(try api(in: c).activeID)
        let tab = try XCTUnwrap(c.controller(id))
        c.handle(.toggleToolFloat(ToolFloat.scratch.id))
        c.handle(.toggleToolFloat(ToolFloat.scratch.id))
        let scratch = try XCTUnwrap(c.floats.scratch(in: id)?.token)
        c.handle(.splitVertical)
        let before = tiled(tab)
        let focused = try XCTUnwrap(tab.focusedPaneToken)

        c.handle(.movePaneToScratch)

        XCTAssertEqual(tiled(tab), before.map { $0 == focused ? scratch : $0 })
        XCTAssertEqual(c.floats.scratch(in: id)?.token, focused)
        XCTAssertTrue(spawned.allSatisfy { !$0.terminated })
    }

    func test_aPaneSwapsWithAnotherTabsScratch_andEachRefusalLeavesItInPlace() throws {
        let c = makeWindow()
        let source = try api(in: c)
        let to = try XCTUnwrap(source.activeID)
        c.handle(.toggleToolFloat(ToolFloat.scratch.id))
        c.handle(.toggleToolFloat(ToolFloat.scratch.id))
        let displaced = try XCTUnwrap(c.floats.scratch(in: to))
        c.handle(.newTab)
        let from = try XCTUnwrap(source.activeID)
        let pane = try XCTUnwrap(c.controller(from)?.paneHandles.first)
        XCTAssertEqual(try code(c, ControlArgs(pane: .token(displaced.token), scratch: true)), .refused)

        _ = try move(c, ControlArgs(tab: address(to, in: c), pane: .token(pane.token), scratch: true)).get()

        XCTAssertEqual(source.activeID, from)
        XCTAssertFalse(c.floats.isOpen)
        XCTAssertEqual(tiled(c.controller(from)), [displaced.token])
        XCTAssertEqual(c.floats.scratch(in: to)?.token, pane.token)
        XCTAssertEqual(pane.surfaceID.flatMap(c.attentionCoordinator.registeredTab), to)
        XCTAssertEqual(displaced.surfaceID.flatMap(c.attentionCoordinator.registeredTab), from)
        XCTAssertTrue(spawned.allSatisfy { !$0.terminated })
    }

    func test_scratchAndADrawerSwap_eachTakingTheOthersPlace() throws {
        let c = makeWindow()
        let id = try XCTUnwrap(try api(in: c).activeID)
        let tab = try XCTUnwrap(c.controller(id))
        c.handle(.toggleBottomDrawer)
        let drawer = try XCTUnwrap(tab.drawerHandle(.bottom)?.token)
        c.handle(.toggleToolFloat(ToolFloat.scratch.id))
        c.handle(.toggleToolFloat(ToolFloat.scratch.id))
        let scratch = try XCTUnwrap(c.floats.scratch(in: id)?.token)

        _ = try move(c, ControlArgs(pane: .token(scratch), edge: .bottom)).get()

        XCTAssertEqual(tab.drawerHandle(.bottom)?.token, scratch)
        XCTAssertEqual(c.floats.scratch(in: id)?.token, drawer)

        _ = try move(c, ControlArgs(pane: .token(scratch), scratch: true)).get()

        XCTAssertEqual(tab.drawerHandle(.bottom)?.token, drawer)
        XCTAssertEqual(c.floats.scratch(in: id)?.token, scratch)
        XCTAssertTrue(spawned.allSatisfy { !$0.terminated })
    }

    func test_aPageInScratchKeepsItsSession_andZenReadsIt_butNotAnAgentsFloatPage() throws {
        let c = makeWindow()
        let id = try XCTUnwrap(try api(in: c).activeID)
        let tab = try XCTUnwrap(c.controller(id))
        let anchor = try XCTUnwrap(tab.focusedPaneToken)
        let token = try XCTUnwrap(
            c.openPage(PageLaunch(address: "about:blank"), beside: anchor, in: id, toward: .right, cwd: nil))
        let page = try XCTUnwrap(c.page(token: token)?.page.page)
        let login = tab.openFloatPage(PageLaunch(address: "", record: PaneRecord(parent: anchor)), cwd: nil)

        _ = try move(c, ControlArgs(pane: .token(token), scratch: true)).get()

        let held = try XCTUnwrap(c.page(token: token))
        XCTAssertEqual(held.page.location, .scratch)
        XCTAssertTrue(held.page.page === page)
        let inScratch = try XCTUnwrap(PagePlace(window: c, tab: id, pane: held.page))
        XCTAssertNil(PageResponder.floatRefusal(inScratch))
        let float = try XCTUnwrap(c.page(token: login))
        let signingIn = try XCTUnwrap(PagePlace(window: c, tab: id, pane: float.page))
        XCTAssertEqual(PageResponder.floatRefusal(signingIn)?.code, .refused)
        XCTAssertEqual(try code(c, ControlArgs(pane: .token(login), scratch: true)), .badRequest)

        _ = try move(c, ControlArgs(tab: address(id, in: c), pane: .token(token))).get()

        XCTAssertEqual(c.page(token: token)?.page.location, .tree)
        XCTAssertTrue(c.page(token: token)?.page.page === page)
    }

    func test_aWaitingAgentsDrawerCardGoes_whenItsPaneMovesToTheLayout() throws {
        let config = GeneralConfig.current
        defer { AppConfig.state.general = config }
        AppConfig.state.general.attentionToast = .sticky
        let c = makeWindow()
        let source = try api(in: c)
        let tab = try XCTUnwrap(source.activeID)
        c.handle(.toggleBottomDrawer)
        let drawer = try XCTUnwrap(c.controller(tab)?.drawerHandle(.bottom))
        let surface = try XCTUnwrap(drawer.surfaceID)
        c.handle(.toggleBottomDrawer)
        c.handle(.newTab)
        c.attentionCoordinator.programLaunched(surface, "claude")
        c.attentionCoordinator.programStatusChanged(
            surface: surface, status: TerminalProgramStatus(state: .blocked(.permission), app: "claude-code"))
        drainMainQueue()
        let content = try XCTUnwrap(c.window.contentView)
        let cards = { self.descendants(of: content).compactMap { $0 as? ToastView }.filter { !$0.isDismissing }.count }
        XCTAssertEqual(cards(), 1)

        _ = try move(c, ControlArgs(tab: address(tab, in: c), pane: .token(drawer.token))).get()

        drainMainQueue()
        XCTAssertEqual(cards(), 0)
        XCTAssertEqual(c.attentionCoordinator.agentListing(for: surface)?.state, .waiting)
    }

    func test_theWorkedExampleIsRearrangedByPlaceInItsLayout_andTheUsersFocusStays() throws {
        let c = makeWindow()
        let tab = try XCTUnwrap(try api(in: c).activeController)
        c.handle(.splitVertical)
        c.handle(.splitVertical)
        c.handle(.splitHorizontal)
        let panes = tiled(tab)
        let (a, b, column, d) = (panes[0], panes[1], panes[2], panes[3])
        let focused = tab.focusedPaneToken

        _ = try move(c, ControlArgs(pane: .token(a), beside: .token(d), side: .right)).get()
        XCTAssertEqual(tiled(tab), [b, column, d, a])
        _ = try move(c, ControlArgs(pane: .token(column), between: [.token(b), .token(d)])).get()
        XCTAssertEqual(tiled(tab), [b, column, d, a])
        XCTAssertEqual(
            try move(c, ControlArgs(pane: .token(column), between: [.token(b), .token(d)])).refusalMessage,
            "Pane \(column) is already in that place.")
        _ = try move(c, ControlArgs(pane: .token(b), layoutEdge: .down)).get()
        XCTAssertEqual(tiled(tab), [column, d, a, b])

        let frames = Dictionary(uniqueKeysWithValues: tab.tiledFrames.map { ($0.token, $0.frame) })
        let row = try [column, d, a].map { try XCTUnwrap(frames[$0]) }
        let under = try XCTUnwrap(frames[b])
        XCTAssertEqual(Set(row.map(\.minY)).count, 1)
        XCTAssertEqual(under.width, row[2].maxX - row[0].minX, accuracy: 1)
        XCTAssertEqual(tab.focusedPaneToken, focused)

        XCTAssertEqual(try code(c, ControlArgs(pane: .token(b), layoutEdge: .down)), .refused)
        XCTAssertEqual(try code(c, ControlArgs(pane: .token(b), between: [.token(column), .token(a)])), .refused)
        XCTAssertEqual(try code(c, ControlArgs(pane: .token(d), beside: .token(b), side: .down)), nil)
        XCTAssertEqual(try code(c, ControlArgs(pane: .token(a), beside: .token(b), side: .down)), .failed)
        XCTAssertEqual(tiled(tab).count, 4)
        XCTAssertEqual(tab.focusedPaneToken, focused)

        c.handle(.toggleZoom)
        XCTAssertEqual(try code(c, ControlArgs(pane: .token(b), layoutEdge: .up)), .refused)
    }

    func test_aPlaceInALayoutTakesAPaneFromAnotherTabAndFromADrawer() throws {
        let c = makeWindow()
        let source = try api(in: c)
        let from = try XCTUnwrap(source.activeID)
        c.handle(.splitVertical)
        let pane = try XCTUnwrap(c.controller(from)?.focusedPaneToken)
        c.handle(.newTab)
        let to = try XCTUnwrap(source.activeID)
        let tab = try XCTUnwrap(c.controller(to))
        let target = try XCTUnwrap(tab.focusedPaneToken)

        _ = try move(c, ControlArgs(pane: .token(pane), beside: .token(target), side: .up)).get()
        XCTAssertEqual(tiled(tab), [pane, target])
        XCTAssertEqual(tab.focusedPaneToken, target)

        c.handle(.toggleBottomDrawer)
        let drawer = try XCTUnwrap(tab.drawerHandle(.bottom)?.token)
        XCTAssertEqual(
            try code(c, ControlArgs(pane: .token(pane), beside: .token(drawer), side: .up)), .badRequest)
        _ = try move(c, ControlArgs(pane: .token(drawer), between: [.token(pane), .token(target)])).get()
        XCTAssertEqual(tiled(tab), [pane, drawer, target])
    }

    private func guideExample() throws -> [PaneCommands.Move] {
        let guide = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/AgentSetup/Shared/Guides/move.md")
        let text = try String(contentsOf: guide, encoding: .utf8)
        let example = try XCTUnwrap(text.components(separatedBy: "### Worked example").last)
        let block = try XCTUnwrap(example.components(separatedBy: "```sh\n").dropFirst().first)
        return try XCTUnwrap(block.components(separatedBy: "```").first).split(separator: "\n").map { line in
            let words = line.prefix { $0 != "#" }.split(separator: " ").dropFirst().map(String.init)
            return try XCTUnwrap(try Zen.parseAsRoot(words) as? PaneCommands.Move)
        }
    }

    func test_theMoveGuidesWorkedExampleLandsInTheLayoutItDraws() throws {
        let c = makeWindow()
        let tab = try XCTUnwrap(try api(in: c).activeController)
        c.handle(.splitVertical)
        c.handle(.splitVertical)
        c.handle(.splitHorizontal)
        let tokens = Dictionary(uniqueKeysWithValues: zip(["a", "b", "c", "d"], tiled(tab)))
        func token(_ address: ControlAddress.Pane?) throws -> ControlAddress.Pane? {
            guard case .name(let name)? = address else { return address }
            return .token(try XCTUnwrap(tokens[name]))
        }

        for command in try guideExample() {
            var args = command.args
            args.pane = try token(args.pane)
            args.beside = try token(args.beside)
            _ = try move(c, args).get()
        }

        let frames = Dictionary(uniqueKeysWithValues: tab.tiledFrames.map { ($0.token, $0.frame) })
        let a = try XCTUnwrap(frames[try XCTUnwrap(tokens["a"])])
        let b = try XCTUnwrap(frames[try XCTUnwrap(tokens["b"])])
        let below = try XCTUnwrap(frames[try XCTUnwrap(tokens["c"])])
        let d = try XCTUnwrap(frames[try XCTUnwrap(tokens["d"])])
        XCTAssertEqual(a.minX, d.minX)
        XCTAssertNotEqual(a.minY, d.minY)
        XCTAssertGreaterThan(b.minX, a.maxX)
        XCTAssertEqual(b.height, a.union(d).height, accuracy: 1)
        XCTAssertEqual(below.width, a.union(b).width, accuracy: 1)
        XCTAssertGreaterThanOrEqual(abs(below.midY - a.union(d).midY), a.union(d).height / 2)
    }
}
