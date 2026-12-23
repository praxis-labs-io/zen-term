import AppKit
import LayoutKit
import PaneKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

// A tab 2000 by 1000 with a beside b. Its content is 1984 by 992.
@Suite(.leakChecked, .serialized, .scopedMotion)
@MainActor
final class TabDrawerDragTests {
    private let mounted = MountedTab(size: NSSize(width: 2000, height: 1000))
    private var drawerDrops: [String] = []

    init() {
        tab.split(.vertical)
        mounted.settle()
        tab.onPaneDrop = { [weak tab = mounted.tab] token, slot in
            guard let tab else { return }
            if tab.holdsInDrawer(pane: token) {
                _ = tab.moveToLayout(drawerPane: token, at: slot)
            } else {
                tab.place(pane: token, at: slot, focusing: true)
            }
        }
        tab.onDrawerDrop = { [weak self] token, edge in
            guard let self else { return }
            let pane = tab.paneHandles.first { $0.token == token }?.surface.flatMap(address)
            drawerDrops.append("\(pane ?? "another tab's pane") \(edge)")
        }
    }

    isolated deinit {
        mounted.shutdown()
    }

    private var tab: TabController { mounted.tab }

    private func address(_ surface: TerminalSurface) -> String? {
        zip(["a", "b", "drawer"], mounted.spawned).first { $1 === surface }?.0
    }

    private func token(_ name: String) throws -> Int {
        try #require(tab.paneHandles.first { $0.surface.flatMap(address) == name }?.token)
    }

    private var tiled: [String] { tab.layout(address: address).panes.terminals.compactMap(\.terminal) }

    private func pointer(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
        let gutter = ChromeMetrics.windowGutter
        return mounted.root.convert(NSPoint(x: gutter + x, y: mounted.root.bounds.height - gutter - y), to: nil)
    }

    private func drag(_ pane: String, to x: CGFloat, _ y: CGFloat) throws -> PaneDropMark? {
        let token = try token(pane)
        tab.dragPane(token, .began, at: pointer(10, 10))
        tab.dragPane(token, .moved, at: pointer(x, y))
        return try #require(tab.paneDrag).mark
    }

    private func drop(_ pane: String, at x: CGFloat, _ y: CGFloat) throws {
        tab.dragPane(try token(pane), .ended, at: pointer(x, y))
        mounted.settle()
    }

    // In the tab's content, from its top left, as a mark is.
    private func drawn(_ pane: String) throws -> CGRect {
        let frame = try #require(tab.geometry(in: mounted.root).byToken[try token(pane)]?.frame)
        let inWindow = tab.paneHandles.first { $0.surface.flatMap(address) == pane }?.location != .tree
        let gutter = inWindow ? ChromeMetrics.windowGutter : 0
        return frame.offsetBy(dx: -gutter, dy: -gutter)
    }

    @Test func theOutermostBandOfAClosedDrawersEdgeIsTheDrawersBar_andTheBandInsideItIsTheLayoutsLine() throws {
        let bar = CGRect(x: 0, y: 972, width: 1984, height: 20)
        #expect(try drag("a", to: 600, 985) == PaneDropMark(shape: .bar(bar, .bottom), label: "Bottom Drawer"))
        let line = try #require(try drag("a", to: 600, 960))
        guard case .line(let edge) = line.shape, line.label == nil, line.tone == .takes else {
            Issue.record("the band inside the bottom edge showed \(line)")
            return
        }
        #expect(edge.width == 1984 && edge.maxY == 992)
        #expect(edge.height < bar.height)

        try drop("a", at: 600, 960)
        let taken = try drawn("a")
        #expect(taken.width == 1984 && taken.maxY == 992, "a took \(taken), not the layout's bottom edge")
        #expect(tab.drawerHandle(.bottom) == nil)
        #expect(drawerDrops.isEmpty)
    }

    @Test(arguments: [(DrawerEdge.bottom, 600.0, 985.0, "Bottom Drawer"), (.right, 1978.0, 400.0, "Right Drawer")])
    func aDropOnAClosedDrawersEdgeShowsALabeledBarAlongIt_andAsksForTheDrawerMove(
        _ edge: DrawerEdge, x: Double, y: Double, label: String
    ) throws {
        let bar =
            edge == .bottom
            ? CGRect(x: 0, y: 972, width: 1984, height: 20) : CGRect(x: 1964, y: 0, width: 20, height: 992)
        #expect(try drag("a", to: x, y) == PaneDropMark(shape: .bar(bar, edge), label: label))
        tab.focusPane(token: try token("b"))
        try drop("a", at: x, y)
        #expect(drawerDrops == ["a \(edge)"], "the dragged pane moves, focused or not")
    }

    @Test(arguments: [
        (DrawerEdge.bottom, 600.0, 985.0, "Swaps With Bottom Drawer"),
        (.right, 1978.0, 400.0, "Swaps With Right Drawer"),
    ])
    func aHiddenDrawerThatHoldsAPaneShowsTheBar_andAsksForTheSwap(
        _ edge: DrawerEdge, x: Double, y: Double, label: String
    ) throws {
        tab.toggleDrawer(edge)
        tab.toggleDrawer(edge)
        mounted.settle()
        #expect(tab.drawerHandle(edge) != nil, "premise: the hidden drawer keeps its pane")

        let mark = try #require(try drag("a", to: x, y), "a hidden drawer's edge showed no bar")
        let bar =
            edge == .bottom
            ? CGRect(x: 0, y: 972, width: 1984, height: 20) : CGRect(x: 1964, y: 0, width: 20, height: 992)
        #expect(mark.shape == .bar(bar, edge))
        #expect(mark.label == label)
        try drop("a", at: x, y)
        #expect(drawerDrops == ["a \(edge)"])
    }

    @Test func anOpenDrawerThatHoldsAPaneShowsTheSameBar_namingTheDrawer() throws {
        tab.toggleDrawer(.bottom)
        mounted.settle()
        let occupied = try drawn("drawer")
        let bar = PaneDropMark.Shape.bar(CGRect(x: 0, y: 972, width: 1984, height: 20), .bottom)

        let open = try #require(try drag("a", to: 600, occupied.midY))
        #expect(open.shape == bar)
        #expect(open.label == "Swaps With Bottom Drawer")
        try drop("a", at: 600, occupied.midY)
        #expect(drawerDrops == ["a bottom"])

        tab.toggleDrawer(.bottom)
        mounted.settle()
        #expect(try drag("a", to: 600, 985) == PaneDropMark(shape: bar, label: "Swaps With Bottom Drawer"))
    }

    @Test func aPaneOfAnotherTabMarksAnEdge_andDropsOnADrawer_andSwapsWithNoTiledPane() {
        let visitor = -1
        var landed: PaneSlot?
        tab.onPaneDrop = { landed = $1 }
        tab.dragPane(visitor, .began, at: pointer(10, 10))
        tab.dragPane(visitor, .moved, at: pointer(500, 496))
        guard let mark = tab.paneDrag?.mark, mark.label == nil, mark.tone == .takes else {
            Issue.record("the middle of a pane showed \(String(describing: tab.paneDrag?.mark))")
            return
        }
        #expect(tab.paneDrag?.dimmed == nil)
        tab.dragPane(visitor, .ended, at: pointer(200, 496))
        guard case .edge(_, .left) = landed else {
            Issue.record("the pane landed at \(String(describing: landed))")
            return
        }
        tab.dragPane(visitor, .began, at: pointer(10, 10))
        tab.dragPane(visitor, .ended, at: pointer(600, 985))
        #expect(drawerDrops == ["another tab's pane bottom"])
    }

    @Test func theOnlyTiledPaneIsTakenByAnEmptyDrawer() throws {
        tab.close(pane: try token("b"), by: .agent)
        mounted.settle()
        #expect(try drag("a", to: 600, 985)?.tone == .takes)
        try drop("a", at: 600, 985)
        #expect(drawerDrops == ["a bottom"])
    }

    @Test func aDrawersPaneDropsOnASlot_takesItsPlaceInTheLayout_andItsDrawerCloses() throws {
        tab.toggleDrawer(.bottom)
        mounted.settle()
        let own = try drawn("drawer")
        #expect(try drag("drawer", to: own.midX, own.midY) == nil, "a drawer is no target for its own pane")
        #expect(tab.paneDrag?.dimmed == own)

        let a = try drawn("a")
        let mark = try #require(try drag("drawer", to: 100, 300))
        #expect(mark == PaneDropMark(shape: .area(CGRect(x: a.minX, y: a.minY, width: a.width / 2, height: a.height))))
        try drop("drawer", at: 100, 300)

        #expect(tiled == ["drawer", "a", "b"])
        #expect(tab.drawerHandle(.bottom) == nil)
        let taken = try drawn("drawer")
        #expect(taken.minX == 0 && taken.height == 992, "the drawer's pane took \(taken)")
        #expect(mounted.spawned.count == 3)
    }

    @Test func aDrawersPaneOverTheMiddleOfATiledPaneMarksASwapWithIt_andTheDropAsksForThatSwap() throws {
        tab.toggleDrawer(.bottom)
        mounted.settle()
        var landed: PaneSlot?
        tab.onPaneDrop = { landed = $1 }
        let b = try drawn("b")

        let mark = try #require(try drag("drawer", to: b.midX, b.midY))
        #expect(mark.shape == .area(b))
        #expect(mark.tone == .takes)
        #expect(try #require(mark.label).hasPrefix("Swaps With "))
        try drop("drawer", at: b.midX, b.midY)

        #expect(tab.token(tradingPlacesAt: try #require(landed)) == (try token("b")))
    }

    @Test func aDrawerThatOpensMidDragEndsTheDrag_andTheReleaseDropsNothing() throws {
        _ = try drag("a", to: 1500, 300)
        tab.toggleDrawer(.bottom)
        #expect(tab.paneDrag == nil)
        try drop("a", at: 1500, 300)
        #expect(tiled == ["a", "b"])
    }

    @Test func aHeaderWhosePaneHasGoneEndsItsDrag() throws {
        _ = try drag("a", to: 1500, 300)
        tab.dragPane(nil, .cancelled, at: .zero)
        #expect(tab.paneDrag == nil)
    }
}
