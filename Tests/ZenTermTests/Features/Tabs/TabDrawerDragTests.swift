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

    private func drag(_ pane: String, to x: CGFloat, _ y: CGFloat) throws -> PaneDropOverlay.Shown {
        let token = try token(pane)
        tab.dragPane(token, .began, at: pointer(10, 10))
        tab.dragPane(token, .moved, at: pointer(x, y))
        return try #require(tab.paneDrag?.shown)
    }

    private func drop(_ pane: String, at x: CGFloat, _ y: CGFloat) throws {
        tab.dragPane(try token(pane), .ended, at: pointer(x, y))
        mounted.settle()
    }

    // In the tab's content, from its top left, as a preview is.
    private func drawn(_ pane: String) throws -> CGRect {
        let frame = try #require(tab.geometry(in: mounted.root).byToken[try token(pane)]?.frame)
        let inWindow = tab.paneHandles.first { $0.surface.flatMap(address) == pane }?.location != .tree
        let gutter = inWindow ? ChromeMetrics.windowGutter : 0
        return frame.offsetBy(dx: -gutter, dy: -gutter)
    }

    private func expect(_ pane: String, took preview: CGRect, sourceLocation: SourceLocation = #_sourceLocation) throws
    {
        let taken = try drawn(pane)
        let offsets = [
            taken.minX - preview.minX, taken.minY - preview.minY, taken.width - preview.width,
            taken.height - preview.height,
        ]
        #expect(
            offsets.allSatisfy { abs($0) <= 1 }, "the preview showed \(preview) and the pane took \(taken)",
            sourceLocation: sourceLocation)
    }

    @Test func theOutermostBandOfAClosedDrawersEdgeIsTheDrawer_andTheBandInsideItIsTheLayoutsEdge() throws {
        guard case .preview(let drawer, "Bottom Drawer") = try drag("a", to: 600, 985) else {
            Issue.record("the bottom edge showed no drawer")
            return
        }
        guard case .preview(let rootEdge, nil) = try drag("a", to: 600, 960) else {
            Issue.record("the band inside the bottom edge showed no slot")
            return
        }
        #expect(drawer != rootEdge)
        #expect(drawer.maxY == 992 && drawer.width == 1984)

        try drop("a", at: 600, 960)
        try expect("a", took: rootEdge)
        #expect(tab.drawerHandle(.bottom) == nil)
        #expect(drawerDrops.isEmpty)
    }

    @Test(arguments: [(DrawerEdge.bottom, 600.0, 985.0), (.right, 1978.0, 400.0)])
    func aDropOnAClosedDrawersEdgeShowsABarAlongIt_andAsksForTheDrawerMove(
        _ edge: DrawerEdge, x: Double, y: Double
    ) throws {
        let bar =
            edge == .bottom
            ? CGRect(x: 0, y: 972, width: 1984, height: 20) : CGRect(x: 1964, y: 0, width: 20, height: 992)
        #expect(try drag("a", to: x, y) == .preview(bar, label: edge == .bottom ? "Bottom Drawer" : nil))
        tab.focusPane(token: try token("b"))
        try drop("a", at: x, y)
        #expect(drawerDrops == ["a \(edge)"], "the dragged pane moves, focused or not")
    }

    @Test(arguments: [(DrawerEdge.bottom, 600.0, 985.0), (.right, 1978.0, 400.0)])
    func aHiddenDrawerThatHoldsAPaneShowsTheBar_andAsksForTheSwap(_ edge: DrawerEdge, x: Double, y: Double) throws {
        tab.toggleDrawer(edge)
        tab.toggleDrawer(edge)
        mounted.settle()
        #expect(tab.drawerHandle(edge) != nil, "premise: the hidden drawer keeps its pane")

        guard case .preview(let bar, let label) = try drag("a", to: x, y) else {
            Issue.record("a hidden drawer's edge showed no bar")
            return
        }
        #expect(
            bar
                == (edge == .bottom
                    ? CGRect(x: 0, y: 972, width: 1984, height: 20) : CGRect(x: 1964, y: 0, width: 20, height: 992)))
        #expect(label?.hasPrefix("Swaps With ") == (edge == .bottom ? true : nil))
        try drop("a", at: x, y)
        #expect(drawerDrops == ["a \(edge)"])
    }

    @Test func anOccupiedDrawerNamesThePaneItSwapsOut_andThePreviewIsTheDrawer() throws {
        tab.toggleDrawer(.bottom)
        mounted.settle()
        let occupied = try drawn("drawer")

        let shown = try drag("a", to: 600, occupied.midY)
        guard case .preview(let preview, let label?) = shown else {
            Issue.record("an occupied drawer showed \(shown)")
            return
        }
        #expect(label.hasPrefix("Swaps With "))
        #expect(label.count > "Swaps With ".count)
        try drop("a", at: 600, occupied.midY)
        #expect(drawerDrops == ["a bottom"])
        try expect("drawer", took: preview)
    }

    @Test func aPaneOfAnotherTabPreviewsAnEdge_andDropsOnADrawer_andSwapsWithNoTiledPane() {
        let visitor = -1
        var landed: PaneSlot?
        tab.onPaneDrop = { landed = $1 }
        tab.dragPane(visitor, .began, at: pointer(10, 10))
        tab.dragPane(visitor, .moved, at: pointer(500, 496))
        guard case .preview(_, nil) = tab.paneDrag?.shown else {
            Issue.record("the middle of a pane showed \(String(describing: tab.paneDrag?.shown))")
            return
        }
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
        guard case .preview = try drag("a", to: 600, 985) else {
            Issue.record("the layout's only pane was refused an empty drawer")
            return
        }
        try drop("a", at: 600, 985)
        #expect(drawerDrops == ["a bottom"])
    }

    @Test func aDrawersPaneDropsOnASlot_takesThePreviewedFrame_andItsDrawerCloses() throws {
        tab.toggleDrawer(.bottom)
        mounted.settle()
        let own = try drawn("drawer")
        #expect(try drag("drawer", to: own.midX, own.midY) == .nothing, "a drawer is no target for its own pane")

        guard case .preview(let preview, nil) = try drag("drawer", to: 100, 300) else {
            Issue.record("a pane's left edge showed no slot for a drawer's pane")
            return
        }
        #expect(preview.height > own.minY, "the layout was measured with the drawer still open")
        try drop("drawer", at: 100, 300)

        #expect(tiled == ["drawer", "a", "b"])
        #expect(tab.drawerHandle(.bottom) == nil)
        try expect("drawer", took: preview)
        #expect(mounted.spawned.count == 3)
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
