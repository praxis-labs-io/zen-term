import AppKit
import ControlProtocol
import LayoutKit
import PageKit
import PaneKit
import ServerKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized, .scopedMotion)
@MainActor
final class DrawerPageTests {
    private let mounted = MountedTab()
    private var tab: TabController { mounted.tab }

    isolated deinit {
        mounted.shutdown()
    }

    private func open(_ address: String = "", at edge: DrawerEdge = .right, name: String? = nil) -> Int {
        let token = tab.openDrawerPage(
            .init(address: address, record: .init(name: name)), at: edge, cwd: URL(fileURLWithPath: "/tmp"))
        mounted.settle()
        return token
    }

    private func page(_ edge: DrawerEdge = .right) throws -> PageSurface {
        try #require(tab.drawerHandle(edge)?.page)
    }

    private func layoutView() -> LayoutViewMemory.Tab { tab.layoutView { _ in nil } }

    private func apply(_ drawers: LayoutDocument.Drawers, detach: ([TerminalSurface]) -> Void = { _ in }) {
        let current = tab.layout { _ in nil }
        tab.apply(
            LayoutDocument.Tab(key: tab.key, name: nil, panes: current.panes, drawers: drawers, floats: []),
            floatArea: NSSize(width: 900, height: 600), address: { _ in nil }, detach: detach,
            reattaching: { $0 }, adopting: { $0 })
    }

    @Test func aDrawerPagesLinkOpensInANewTabAndNeverBesideIt() throws {
        _ = open()
        let page = try page()
        let link = try #require(URL(string: "https://example.com/next"))
        var opened: [URL] = []
        tab.onOpenLinkInNewTab = { opened.append($0) }

        page.delegate?.page(page, open: link, in: .newTab)

        #expect(opened == [link])
        #expect(page.delegate?.pageCanOpenBeside(page) == false)
    }

    @Test func aPageOpensItsDrawer_andTheDrawersToggleHidesAndShowsThatPage() throws {
        let token = open(name: "spec")
        let page = try page()

        #expect(layoutView().rightDrawerOpen)
        #expect(page.view.isDescendant(of: tab.view))
        #expect(!tab.isDrawerFocused, "a page an agent opened took focus")
        #expect(tab.pageHandles.map(\.token) == [token])
        #expect(tab.pageHandles.first?.location == .drawer(.right))
        #expect(tab.geometry(in: mounted.root).byToken[token]?.inWindow == true)

        tab.toggleDrawer(.right)
        mounted.settle()
        #expect(!layoutView().rightDrawerOpen)
        #expect(!page.view.isDescendant(of: tab.view))
        #expect(tab.geometry(in: mounted.root).byToken[token] == nil)

        tab.toggleDrawer(.right)
        mounted.settle()
        #expect(try self.page() === page, "the toggle replaced the page")
        #expect(page.view.isDescendant(of: tab.view))
        #expect(tab.isDrawerFocused)
        #expect(mounted.spawned.count == 1, "the toggle started a shell over the page")
    }

    @Test func aDrawersShell_handsOnAnUnseenTurnEnd() throws {
        tab.toggleDrawer(.right)
        mounted.settle()
        let drawer = try #require(tab.drawerHandle(.right))
        let surface = try #require(drawer.surface)
        var loaded: [SurfaceID: Bool] = [:]
        tab.onSurfaceEvent = { _, event in
            if case .recordLoaded(let id, let record) = event { loaded[id] = record.turnUnseen }
        }

        _ = surface.delegate?.surface(surface, reattachedWithLabels: [ServerLabel.turnUnseen: "true"])

        #expect(loaded == [try #require(drawer.surfaceID): true])
    }

    @Test func theOverlayStateSaysWhichEdgeHoldsAPage_openOrHidden_untilThePageCloses() {
        tab.toggleDrawer(.bottom)
        let token = open()
        #expect(tab.overlayState.rightHoldsPage)
        #expect(!tab.overlayState.bottomHoldsPage, "a shell is no page")

        tab.toggleDrawer(.right)
        #expect(tab.overlayState.rightHoldsPage)

        var redrawn: OverlayState?
        tab.onOverlayStateChanged = { [unowned self] in redrawn = tab.overlayState }
        tab.close(pane: token, by: .agent)
        #expect(redrawn?.rightHoldsPage == false, "the dock was not told the page left")
    }

    @Test func aPageEndsTheShellInItsEdge_andOnlyThatOne() throws {
        tab.toggleDrawer(.right)
        tab.toggleDrawer(.bottom)
        let right = try #require(tab.drawerHandle(.right)?.surface as? RecordingSurface)
        let bottom = try #require(tab.drawerHandle(.bottom)?.surface as? RecordingSurface)

        _ = open()

        #expect(right.terminated && right.closer == .agent)
        #expect(!bottom.terminated)
        #expect(tab.drawerSurfaceIDs.right == nil)
        #expect(layoutView().rightDrawerOpen && layoutView().bottomDrawerOpen)
    }

    @Test func anEdgeHoldingAPage_loadsTheNextAddressInIt_andTakesItsNameAndOpens() throws {
        let token = open(name: "spec")
        let page = try page()
        tab.toggleDrawer(.right)

        let second = open("http://localhost:1/notes", name: "notes")

        #expect(second == token)
        #expect(try self.page() === page)
        #expect(page.savedAddress?.absoluteString == "http://localhost:1/notes")
        #expect(tab.drawerHandle(.right)?.record.name == "notes")
        #expect(layoutView().rightDrawerOpen)
    }

    @Test func reopeningADrawerPageUpdatesOutlivesParentAndPersistsIt() throws {
        let token = tab.openDrawerPage(
            .init(address: "http://localhost:1/spec", record: .init(name: "spec", parent: 5, outlivesParent: false)),
            at: .right, cwd: URL(fileURLWithPath: "/tmp"))
        mounted.settle()
        #expect(tab.drawerHandle(.right)?.record == PaneRecord(name: "spec", parent: 5, outlivesParent: false))

        let reused = tab.openDrawerPage(
            .init(address: "http://localhost:1/spec", record: .init(name: "spec", parent: 5, outlivesParent: true)),
            at: .right, cwd: URL(fileURLWithPath: "/tmp"))
        mounted.settle()

        #expect(reused == token)
        #expect(tab.drawerHandle(.right)?.record == PaneRecord(name: "spec", parent: 5, outlivesParent: true))
        let saved = tab.layout { _ in nil }.drawers
        #expect(saved.right?.record == LayoutDocument.Record(name: "spec", parent: 5, outlivesParent: true))
        tab.close(pane: token, by: .agent)

        let restored = MountedTab()
        defer { restored.shutdown() }
        restored.tab.restoreDrawers(saved, view: nil)
        restored.settle()
        #expect(
            restored.tab.drawerHandle(.right)?.record
                == PaneRecord(name: "spec", parent: 5, outlivesParent: true, labelsPending: true))
    }

    @Test func aPageCountsAsNoRunningDrawer_whereAProgramDoes() throws {
        _ = open()
        tab.toggleDrawer(.right)
        tab.toggleDrawer(.bottom)
        #expect(!tab.hasBusyDrawer)
        #expect(tab.hiddenRunningDrawers.isEmpty)

        (tab.drawerHandle(.bottom)?.surface as? RecordingSurface)?.isBusy = true
        tab.toggleDrawer(.bottom)

        #expect(tab.hasBusyDrawer)
        #expect(tab.hiddenRunningDrawers == [.bottom])
    }

    @Test func closingThePageFreesItsEdge_andTheNextToggleStartsAShell() throws {
        let token = open()
        #expect(!tab.isTreePane(token: token), "its close would close a single-pane tab")

        tab.close(pane: token, by: .agent)

        #expect(tab.drawerHandle(.right) == nil)
        #expect(tab.pageHandles.isEmpty)
        #expect(!layoutView().rightDrawerOpen)

        tab.toggleDrawer(.right)
        #expect(tab.drawerHandle(.right)?.surface != nil)
        #expect(mounted.spawned.count == 2)
    }

    @Test func focusingAHiddenDrawersPage_opensTheDrawerAndFocusesIt() {
        let token = open()
        tab.toggleDrawer(.right)

        tab.focusPane(token: token)

        #expect(layoutView().rightDrawerOpen)
        #expect(tab.isDrawerFocused)
    }

    @Test func focusingThePageInFocusMode_keepsFocusMode() {
        let token = open()
        tab.focusPane(token: token)
        tab.toggleZoom()

        tab.focusPane(token: token)

        #expect(tab.isZoomed)
        #expect(tab.isDrawerFocused)
    }

    @Test func aDrawerGivesWayToNoPageItsOwnPaneOpens_andToARelayedCallerOnlyForAPageItOpened() throws {
        func refusal(
            _ held: PaneHandle, _ caller: ControlCaller?, pane: ControlAddress.Pane? = nil
        ) -> ControlErrorCode? {
            let request = ControlRequest(
                id: 1, cmd: .pageOpen, args: ControlArgs(force: true, pane: pane, drawer: .right), caller: caller)
            return ControlResponder.replacementRefusal(of: held, at: .right, for: request)?.code
        }
        tab.toggleDrawer(.right)
        let shell = try #require(tab.drawerHandle(.right))
        #expect(refusal(shell, ControlCaller(pane: shell.token, cwd: nil)) == .refused)
        #expect(refusal(shell, ControlCaller(pane: 5, cwd: nil)) == nil)
        #expect(refusal(shell, nil) == .badRequest, "a page replaced the front tab's drawer from outside a pane")
        #expect(refusal(shell, nil, pane: .token(5)) == nil)
        #expect(refusal(shell, ControlCaller(pane: 5, cwd: nil, terminal: "air/t7")) == .refused)

        _ = tab.openDrawerPage(.init(address: "", record: .init(parent: 5)), at: .right, cwd: nil)
        let page = try #require(tab.drawerHandle(.right))
        #expect(refusal(page, ControlCaller(pane: 6, cwd: nil)) == nil)
        #expect(refusal(page, ControlCaller(pane: 5, cwd: nil, terminal: "air/t7")) == nil)
        #expect(refusal(page, ControlCaller(pane: 6, cwd: nil, terminal: "air/t7")) == .refused)
    }

    @Test func aDrawersPageTakesNoResize() {
        let token = open()

        #expect(throws: TabController.ResizeRefusal.drawer) {
            try tab.resize(token: token, axis: .vertical, to: .fraction(0.5)).get()
        }
    }

    @Test(arguments: [true, false])
    func aRelaunchRestoresThePage_openOrClosedAsItWas_andMakesNoWebView(_ isOpen: Bool) throws {
        let token = open("http://localhost:1/spec", name: "spec")
        if !isOpen { tab.toggleDrawer(.right) }
        let saved = tab.layout { _ in nil }.drawers
        let view = layoutView()
        tab.close(pane: token, by: .agent)

        let restored = MountedTab()
        defer { restored.shutdown() }
        restored.tab.restoreDrawers(saved, view: view)
        restored.settle()

        let handle = try #require(restored.tab.drawerHandle(.right))
        #expect(handle.token == token)
        #expect(handle.record.name == "spec")
        #expect(handle.page?.savedAddress?.absoluteString == "http://localhost:1/spec")
        #expect(handle.page?.hasWebView == false)
        #expect(restored.tab.layoutView { _ in nil }.rightDrawerOpen == isOpen)
        #expect(restored.tab.layout { _ in nil }.drawers.right?.page?.url == "http://localhost:1/spec")
        #expect(restored.spawned.count == 1, "the page came back as a shell")
    }

    @Test func anotherWritersDocument_keepsThePageItHolds_andClosesOneItDropped() throws {
        let token = open()
        let page = try page()
        var drawers = tab.layout { _ in nil }.drawers
        drawers.right?.page = LayoutDocument.Page(
            url: "http://localhost:1/elsewhere", token: token)

        apply(drawers)
        #expect(try self.page() === page, "another writer's URL replaced the page")

        apply(LayoutDocument.Drawers())
        #expect(tab.drawerHandle(.right) == nil)
    }

    @Test func aPageAnotherWriterPutInAShellsEdge_detachesTheShellAndOpensHidden() throws {
        tab.toggleDrawer(.right)
        let shell = try #require(tab.drawerHandle(.right)?.surface)
        let stored = LayoutDocument.Terminal(
            cwd: "/tmp", page: LayoutDocument.Page(url: "http://localhost:1/spec", token: nil))
        var detached: [TerminalSurface] = []

        apply(LayoutDocument.Drawers(right: stored)) { detached += $0 }

        #expect(detached.contains { $0 === shell }, "the shell ended in place of detaching")
        #expect(try page().savedAddress?.absoluteString == "http://localhost:1/spec")
        #expect(!layoutView().rightDrawerOpen)
    }

    @Test func aShellIsRefusedWhereAPageIs_butNotAddressedAsOne() {
        _ = open()

        #expect(!tab.drawerStartsTerminal(.right))
        #expect(tab.paneHandles.allSatisfy { $0.drawer == nil })
    }
}
