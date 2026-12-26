import AppKit
import ControlProtocol
import PaneKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized, .scopedMotion)
@MainActor
final class TabGeometryTests {
    private let mounted: MountedTab

    init() {
        mounted = MountedTab()
    }

    isolated deinit {
        mounted.shutdown()
    }

    private var tab: TabController { mounted.tab }

    @Test func theWindowSizeHoldingThePaneFloors_isTheCurrentSizeLessTheCanvasRoomAboveThem() throws {
        tab.split(.vertical)
        mounted.settle()
        let canvas = try #require(tab.geometry(in: mounted.root).canvas)
        let needed = NSSize(width: 2 * PaneFloor.width + ChromeMetrics.panelGap, height: PaneFloor.height)
        let window = NSSize(width: 1400, height: 900)

        let floor = try #require(tab.windowSizeHoldingPaneFloors(from: window))

        #expect(abs(floor.width - (window.width - (canvas.width - needed.width))) <= 0.5)
        #expect(abs(floor.height - (window.height - (canvas.height - needed.height))) <= 0.5)
    }

    @Test func aBestFitSplit_followsTheShapeOfTheFocusedPane() throws {
        mounted.resize(to: NSSize(width: 1400, height: 900))
        tab.split(nil)
        mounted.settle()
        tab.split(nil)
        mounted.settle()

        let tokens = tab.paneHandles.map(\.token)
        let frames = try tokens.map { try #require(tab.geometry(in: mounted.root).byToken[$0]).frame }

        #expect(frames.count == 3)
        #expect(frames[1].minX > frames[0].maxX, "a wide pane splits side by side")
        #expect(frames[2].minX == frames[1].minX, "a tall one stacks")
        #expect(frames[2].minY > frames[1].maxY)
    }

    @Test func anOpenDrawer_isMeasuredInTheWindow_andTheCanvasGivesUpItsWidthAndTheGap() throws {
        let pane = try #require(tab.paneHandles.first?.token)
        tab.toggleDrawer(.right)
        mounted.settle()
        let drawer = try #require(tab.paneHandles.first { $0.drawer == .right }?.token)

        let geometry = tab.geometry(in: mounted.root)
        let placed = try #require(geometry.byToken[drawer])
        let canvas = try #require(geometry.canvas)
        let content = mounted.root.bounds.width - 2 * ChromeMetrics.windowGutter

        #expect(placed.inWindow)
        #expect(geometry.byToken[pane]?.inWindow == false)
        #expect(abs(canvas.width + ChromeMetrics.panelGap + placed.frame.width - content) <= 0.5)
        #expect(abs(placed.frame.maxX - (mounted.root.bounds.width - ChromeMetrics.windowGutter)) <= 0.5)
        #expect(placed.frame.minY == ChromeMetrics.windowGutter, "a window frame's origin is top left")
    }

    @Test func aClosedDrawer_hasNoBounds() throws {
        tab.toggleDrawer(.right)
        mounted.settle()
        let drawer = try #require(tab.paneHandles.first { $0.drawer == .right }?.token)
        tab.toggleDrawer(.right)
        mounted.settle()

        #expect(tab.geometry(in: mounted.root).byToken[drawer] == nil)
    }

    @Test func aDrawerInFocusMode_leavesTheCanvasPanesUndrawn() throws {
        let pane = try #require(tab.paneHandles.first?.token)
        tab.toggleDrawer(.right)
        tab.toggleZoom()
        mounted.settle()
        let drawer = try #require(tab.paneHandles.first { $0.drawer == .right }?.token)

        let geometry = tab.geometry(in: mounted.root)

        #expect(geometry.size == nil)
        #expect(geometry.byToken[pane] == nil)
        #expect(geometry.byToken[drawer] != nil)
        #expect(
            tab.windowSizeHoldingPaneFloors(from: NSSize(width: 1400, height: 900)) == nil,
            "a detached canvas holds the window to a width it no longer has")
    }

    @Test func focusingAHiddenPageRevealsIt() throws {
        let pane = try #require(tab.paneHandles.first?.token)
        let page = try #require(
            tab.openPage(.init(address: "", record: .init()), beside: pane, toward: .right, cwd: nil))
        let pageView = try #require(tab.pageHandles.first { $0.token == page }?.page?.view)
        tab.toggleZoom()
        mounted.settle()
        #expect(tab.isZoomed)
        #expect(!pageView.isDescendant(of: tab.view))

        tab.focusPane(token: page)
        mounted.settle()

        #expect(!tab.isZoomed)
        #expect(tab.focusesPage)
        #expect(pageView.isDescendant(of: tab.view))
    }

    @Test func anUnmountedTab_laidOutAgain_reportsTheNewCanvas() throws {
        let before = try #require(tab.geometry().canvas)

        tab.layOutUnmounted(in: NSRect(x: 0, y: 0, width: 900, height: 500))

        #expect(before.width == 1200 - 2 * ChromeMetrics.windowGutter)
        #expect(
            tab.geometry().canvas
                == CGSize(width: 900 - 2 * ChromeMetrics.windowGutter, height: 500 - ChromeMetrics.windowGutter))
    }

    @Test func aResize_refusesADrawerAndFocusMode_andAnswersTheBoundsItReached() throws {
        let pane = try #require(tab.paneHandles.first?.token)
        tab.split(.vertical)
        tab.toggleDrawer(.right)
        mounted.settle()
        let drawer = try #require(tab.paneHandles.first { $0.drawer == .right }?.token)

        let reached = try tab.resize(token: pane, axis: .vertical, to: .fraction(0.5)).get()
        #expect(reached == tab.geometry(in: mounted.root).byToken[pane]?.frame)
        let canvas = try #require(tab.geometry().canvas)
        #expect(abs(reached.width - canvas.width / 2) <= 1)
        #expect(throws: TabController.ResizeRefusal.drawer) {
            try tab.resize(token: drawer, axis: .vertical, to: .fraction(0.5)).get()
        }
        tab.toggleDrawer(.right)
        tab.toggleZoom()
        mounted.settle()
        #expect(throws: TabController.ResizeRefusal.focusMode) {
            try tab.resize(token: pane, axis: .vertical, to: .fraction(0.5)).get()
        }
    }
}
