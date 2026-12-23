import AppKit
import LayoutKit
import PaneKit
import TabKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized, .scopedMotion)
@MainActor
final class TabDrawerMoveTests {
    private let sourceID = TabID(1)
    private let targetID = TabID(2)
    private let source = MountedTab(size: NSSize(width: 2000, height: 1000))
    private let target = MountedTab(size: NSSize(width: 2000, height: 1000))
    private let floats = ToolFloatController(
        presentOverlay: { _ in }, sessionCWD: { nil }, yieldFocus: {}, restoreFocus: {},
        currentTabID: { TabID(1) }, makeSurface: { RecordingSurface() },
        startShell: { _, _, _, _, _ in })

    init() {
        source.tab.split(.vertical)
        source.tab.split(.horizontal)
        source.settle()
    }

    isolated deinit {
        floats.shutdown(by: .agent)
        source.shutdown()
        target.shutdown()
    }

    private var handover: PaneHandover {
        PaneHandover(
            tab: { [self] id in
                switch id {
                case sourceID: source.tab
                case targetID: target.tab
                default: nil
                }
            },
            floats: floats, floatSize: { NSSize(width: 800, height: 500) },
            startShell: { _ in }, openTab: { _ in TabID(99) })
    }

    private func address(_ surface: TerminalSurface) -> String? {
        let named = Array(zip(["a", "b", "c", "d"], source.spawned)) + Array(zip(["x", "y"], target.spawned))
        return named.first { $1 === surface }?.0
    }

    private func pane(_ name: String, in tab: TabController) throws -> PaneHandle {
        try #require(tab.paneHandles.first { $0.surface.flatMap(address) == name })
    }

    private func layout(_ tab: TabController) -> LayoutDocument.Tab { tab.layout(address: address) }

    private func tiled(_ tab: TabController) -> [String] { layout(tab).panes.terminals.compactMap(\.terminal) }

    private static func ratios(_ pane: LayoutDocument.Pane) -> [Double] {
        guard case .split(_, let ratio, let a, let b) = pane else { return [] }
        return [ratio] + ratios(a) + ratios(b)
    }

    private func move(
        _ name: String, from origin: MountedTab, to place: PaneMovePlan.Place
    ) throws -> Result<PaneHandover.Handed, PaneMove.Refusal> {
        let originID = origin === source ? sourceID : targetID
        let handle = try pane(name, in: origin.tab)
        let plan = PaneMovePlan(
            pane: PaneMovePlan.Pane(token: handle.token, tab: originID, location: handle.location),
            place: place, workspace: WorkspaceID(raw: 1), startsShell: false, sourceTab: .stays, focus: .stays)
        let result = handover.perform(plan, moving: handle)
        source.settle()
        target.settle()
        return result
    }

    private func swap(_ name: String, with edge: DrawerEdge, of other: MountedTab) throws {
        let otherID = other === source ? sourceID : targetID
        _ = try move(name, from: source, to: .container(SinglePaneContainer(tab: otherID, drawer: edge))).get()
    }

    @Test func aPaneMovesIntoAHiddenDrawer_whichShows_andTheSurfaceIsTheSame() throws {
        let moving = try pane("b", in: source.tab)
        source.tab.updateRecord(pane: moving.token) { $0.name = "tests" }
        var seen: [SurfaceID] = []
        target.tab.onSurfaceShown = { seen.append($0) }

        _ = try move("b", from: source, to: .container(SinglePaneContainer(tab: targetID, drawer: .bottom))).get()

        let arrived = try #require(target.tab.drawerHandle(.bottom))
        #expect(arrived.surface === moving.surface)
        #expect(arrived.token == moving.token)
        #expect(arrived.surfaceID == moving.surfaceID)
        #expect(arrived.record.name == "tests")
        #expect(target.tab.overlayState.isBottomOpen)
        #expect(tiled(source.tab) == ["a", "c"])
        #expect(seen.isEmpty, "a waiting agent read as seen because it moved")
        #expect(NavRegistry.shared.isLive(token: moving.token))
        #expect(source.spawned.allSatisfy { !$0.terminated && $0.startCount == 1 })
    }

    @Test func aSwapInOneTab_putsTheDrawersPaneInTheExactPlaceThePaneLeft() throws {
        source.tab.toggleDrawer(.right)
        source.settle()
        let before = layout(source.tab)
        let shape = Self.ratios(before.panes)
        try #require(tiled(source.tab) == ["a", "b", "c"])

        try swap("b", with: .right, of: source)

        #expect(tiled(source.tab) == ["a", "d", "c"])
        #expect(Self.ratios(layout(source.tab).panes) == shape)
        #expect(layout(source.tab).drawers.right?.terminal == "b")
        #expect(source.spawned.allSatisfy { !$0.terminated && $0.startCount == 1 })
    }

    @Test func aSwapWithAnotherTabsHiddenDrawer_showsIt_andLeavesItsPaneInTheSourceTab() throws {
        target.tab.toggleDrawer(.bottom)
        target.tab.toggleDrawer(.bottom)
        let shape = Self.ratios(layout(source.tab).panes)

        try swap("a", with: .bottom, of: target)

        #expect(tiled(source.tab) == ["y", "b", "c"])
        #expect(Self.ratios(layout(source.tab).panes) == shape)
        #expect(tiled(target.tab) == ["x"])
        #expect(layout(target.tab).drawers.bottom?.terminal == "a")
        #expect(target.tab.overlayState.isBottomOpen)
    }

    @Test func aSwapBetweenDrawers_leavesTheHiddenOneHidden() throws {
        source.tab.toggleDrawer(.right)
        source.tab.toggleDrawer(.right)
        target.tab.toggleDrawer(.bottom)

        try swap("d", with: .bottom, of: target)

        #expect(layout(source.tab).drawers.right?.terminal == "y")
        #expect(!source.tab.overlayState.isRightOpen)
        #expect(layout(target.tab).drawers.bottom?.terminal == "d")
    }

    @Test func aDrawersPaneMovesToTheEndOfItsTabsLayout_andTheDrawerCloses() throws {
        source.tab.toggleDrawer(.bottom)
        source.settle()

        _ = try move("d", from: source, to: .layout(sourceID, .rootEnd)).get()

        #expect(tiled(source.tab) == ["a", "b", "c", "d"])
        #expect(source.tab.drawerHandle(.bottom) == nil)
        #expect(!source.tab.overlayState.isBottomOpen)
    }

    @Test func aDrawersPaneFitsALayoutThatOnlyHasRoomOnceTheDrawerCloses() throws {
        target.resize(to: NSSize(width: 900, height: 600))
        target.tab.toggleDrawer(.right)
        target.settle()
        try #require(target.tab.arrivalRefusal == .tooSmall)

        #expect(target.tab.layoutTakesDrawerPane(.right))
        _ = try move("y", from: target, to: .layout(targetID, .rootEnd)).get()

        #expect(tiled(target.tab) == ["x", "y"])
    }

    @Test func aDrawersPaneStaysPut_whenTheLayoutHasNoRoom() throws {
        target.resize(to: NSSize(width: 500, height: 600))
        target.tab.toggleDrawer(.right)
        target.settle()

        #expect(!target.tab.layoutTakesDrawerPane(.right))
        if case .failure(.noRoom) = try move("y", from: target, to: .layout(targetID, .rootEnd)) {
        } else {
            Issue.record("expected .noRoom refusal")
        }

        #expect(layout(target.tab).drawers.right?.terminal == "y")
        #expect(target.tab.overlayState.isRightOpen)
    }

    @Test func anAgentsFloatsFollowItIntoADrawer_andTheDisplacedAgentsGoTheOtherWay() throws {
        target.tab.toggleDrawer(.bottom)
        let agent = try pane("a", in: source.tab).token
        let displaced = try pane("y", in: target.tab).token
        let helper = source.tab.openFloatPane(running: nil, cwd: nil, in: .zero)
        let other = target.tab.openFloatPane(running: nil, cwd: nil, in: .zero)
        source.tab.updateRecord(pane: helper) { $0.parent = agent }
        target.tab.updateRecord(pane: other) { $0.parent = displaced }

        try swap("a", with: .bottom, of: target)

        let floats = { (tab: TabController) in tab.paneHandles.filter { $0.location == .float }.map(\.token) }
        #expect(floats(target.tab) == [helper])
        #expect(floats(source.tab) == [other])
    }

    private func apply(
        _ tab: LayoutDocument.Tab, to mounted: MountedTab, transit: LayoutTransit = LayoutTransit()
    ) -> [String] {
        var detached: [String] = []
        mounted.tab.apply(
            tab, floatArea: NSSize(width: 800, height: 500), transit: transit, address: address,
            detach: { detached += $0.compactMap(self.address) }, reattaching: { $0 }, adopting: { $0 })
        mounted.settle()
        return detached
    }

    @Test func anotherMacsSwap_keepsBothSurfaces() throws {
        source.tab.toggleDrawer(.bottom)
        source.settle()
        var swapped = layout(source.tab)
        let (b, d) = (try pane("b", in: source.tab), try pane("d", in: source.tab))
        swapped.panes = swapped.panes.mapTerminals { $0.terminal == "b" ? .init(cwd: nil, terminal: "d") : $0 }
        swapped.drawers.bottom = .init(cwd: nil, terminal: "b")
        let transit = LayoutTransit()
        transit.hold(try #require(source.tab.release(only: b.token)), as: .terminal("b"))
        transit.hold(try #require(source.tab.release(only: d.token)), as: .terminal("d"))

        let detached = apply(swapped, to: source, transit: transit)

        #expect(detached.isEmpty)
        #expect(source.spawned.count == 4)
        #expect(tiled(source.tab) == ["a", "d", "c"])
        #expect(source.tab.drawerHandle(.bottom)?.surface === b.surface)
        #expect(source.tab.drawerHandle(.bottom)?.token == b.token)
        #expect(source.tab.overlayState.isBottomOpen)
    }

    @Test func aDrawerWhoseDocumentNamesAnotherTerminal_showsThatOne_andOneItOmitsStays() throws {
        source.tab.toggleDrawer(.bottom)
        source.settle()
        var other = layout(source.tab)
        other.drawers.bottom = nil
        #expect(apply(other, to: source).isEmpty)
        #expect(source.tab.drawerHandle(.bottom) != nil)

        other.drawers.bottom = .init(cwd: nil, terminal: "elsewhere")
        #expect(apply(other, to: source) == ["d"])

        #expect(source.spawned.count == 5)
        #expect(source.tab.drawerHandle(.bottom)?.surface === source.spawned[4])
        #expect(source.tab.overlayState.isBottomOpen)
    }
}
