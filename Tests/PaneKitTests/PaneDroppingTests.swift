import CoreGraphics
import PaneKit
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
struct PaneDroppingTests {
    private typealias Fixture = PaneLayoutFixture
    private let a = Fixture.a
    private let b = Fixture.b
    private let c = Fixture.c
    private let d = Fixture.d
    private let new = Fixture.new
    private let reach = 20.0

    private func slot(
        _ x: Double, _ y: Double, dragging: PaneID? = nil, holdsPlace: Bool = false,
        in tree: PaneTree = Fixture.example()
    ) -> PaneSlot? {
        tree.slot(
            at: CGPoint(x: x, y: y), dragging: dragging, holdsPlace: holdsPlace, frames: Fixture.frames(tree),
            in: Fixture.canvas, reach: reach)
    }

    @Test func aPointNearAnEdgeOfTheLayout_isThatRootEdge() {
        #expect(slot(10, 1500) == .rootEdge(.left))
        #expect(slot(5990, 1500) == .rootEdge(.right))
        #expect(slot(3000, 5) == .rootEdge(.up))
        #expect(slot(3000, 2995) == .rootEdge(.down))
        #expect(slot(4, 12) == .rootEdge(.left))
    }

    @Test func aPointNearADivider_isThatDivider() {
        #expect(slot(2010, 1500) == .divider(SplitID(1)))
        #expect(slot(3990, 700) == .divider(SplitID(2)))
        #expect(slot(5000, 1490) == .divider(SplitID(3)))
        #expect(slot(2300, 1500) == .edge(of: b, .left))
    }

    @Test func aDividerIsFoundAcrossARealGap() {
        let tree = Fixture.tree(Fixture.row(1, 0.5, Fixture.leaf(a), Fixture.leaf(b)))
        let frames = [a: CGRect(x: 0, y: 0, width: 496, height: 600), b: CGRect(x: 504, y: 0, width: 496, height: 600)]
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 600)
        let found = [478.0, 500, 522].map {
            tree.slot(at: CGPoint(x: $0, y: 300), dragging: nil, frames: frames, in: bounds, reach: reach)
        }
        #expect(found == [.divider(SplitID(1)), .divider(SplitID(1)), .divider(SplitID(1))])
        #expect(
            tree.slot(at: CGPoint(x: 470, y: 300), dragging: nil, frames: frames, in: bounds, reach: reach)
                == .edge(of: a, .right))
    }

    @Test func aPointInsideAPane_isItsNearestEdge() {
        #expect(slot(300, 1500) == .edge(of: a, .left))
        #expect(slot(1700, 1500) == .edge(of: a, .right))
        #expect(slot(1000, 200) == .edge(of: a, .up))
        #expect(slot(1000, 2800) == .edge(of: a, .down))
        #expect(slot(5000, 2600) == .edge(of: d, .down))
    }

    @Test func theMiddleThirdOfAPaneSwapsWithADraggedPaneOfTheLayout_andTheRestIsAnEdge() {
        #expect(slot(1000, 1500, dragging: b) == .swap(with: a))
        #expect(slot(700, 1050, dragging: b) == .swap(with: a))
        #expect(slot(1300, 1950, dragging: b) == .swap(with: a))
        #expect(slot(600, 1500, dragging: b) == .edge(of: a, .left), "in the middle half, outside the middle third")
        #expect(slot(1400, 1500, dragging: b) == .edge(of: a, .right))
        #expect(slot(1000, 900, dragging: b) == .edge(of: a, .up))
        #expect(slot(1000, 2100, dragging: b) == .edge(of: a, .down))
        #expect(slot(1000, 1500, dragging: new) == .edge(of: a, .down), "a pane from outside has no place to trade")
        #expect(slot(1000, 1500) == .edge(of: a, .down))
    }

    @Test func aPaneOutsideTheLayoutThatHoldsAPlaceSwapsOnTheMiddleThirdToo() {
        #expect(slot(1000, 1500, holdsPlace: true) == .swap(with: a))
        #expect(slot(5000, 2250, holdsPlace: true) == .swap(with: d))
        #expect(slot(600, 1500, holdsPlace: true) == .edge(of: a, .left))
        #expect(slot(10, 1500, holdsPlace: true) == .rootEdge(.left))
    }

    @Test func aDividersBandIsTheGapItRunsAlong_asLongAsTheMembersItSeparates() throws {
        let tree = Fixture.example()
        let frames = try #require(tree.root.frames(in: Fixture.canvas, gap: 8))
        let (a, b, c, d) = try (#require(frames[a]), #require(frames[b]), #require(frames[c]), #require(frames[d]))

        let beside = try #require(tree.dividerBand(of: SplitID(2), frames: frames))
        #expect(beside.axis == .vertical)
        #expect(beside.band == CGRect(x: b.maxX, y: 0, width: c.minX - b.maxX, height: 3000))

        let between = try #require(tree.dividerBand(of: SplitID(3), frames: frames))
        #expect(between.axis == .horizontal)
        #expect(between.band == CGRect(x: c.minX, y: c.maxY, width: c.width, height: d.minY - c.maxY))
        #expect(between.band.height == 8)

        #expect(try #require(tree.dividerBand(of: SplitID(1), frames: frames)).band.minX == a.maxX)
        #expect(tree.dividerBand(of: SplitID(7), frames: frames) == nil)
    }

    @Test func aSwapLandsOnTheOtherPanesFrame() {
        let tree = Fixture.example()
        let frames = Fixture.frames(tree)
        #expect(tree.drop(a, at: .swap(with: d), in: Fixture.canvas, gap: 0) == frames[d].map(PaneDrop.lands))
        #expect(tree.drop(new, at: .swap(with: d), in: Fixture.canvas, gap: 0) == nil)
        #expect(tree.drop(a, at: .swap(with: a), in: Fixture.canvas, gap: 0) == nil)
    }

    @Test func theDraggedPaneAndAPointOutsideTheLayout_giveNoSlot() {
        #expect(slot(1000, 1500, dragging: a) == nil)
        #expect(slot(1000, 2600, dragging: b) == .edge(of: a, .down))
        #expect(slot(-5, 1500) == nil)
        #expect(slot(1000, 3001) == nil)
    }

    @Test(arguments: [
        PaneSlot.edge(of: PaneID(2), .right), .edge(of: PaneID(3), .up), .divider(SplitID(2)),
        .divider(SplitID(3)), .rootEdge(.left), .rootEdge(.down), .rootEnd,
    ])
    func aDropLandsOnTheFrameThePaneTakes(_ slot: PaneSlot) throws {
        let canvas = CGRect(x: 40, y: 30, width: 2400, height: 1500)
        for leaf in [new, a] {
            let tree = Fixture.example()
            let placed = try #require(tree.placing(leaf, at: slot, newSplit: SplitIDMint().mint))
            let taken = try #require(placed.root.frames(in: canvas, gap: 8)?[leaf])
            let staysPut = leaf == a && slot == .rootEdge(.left)
            #expect(tree.drop(leaf, at: slot, in: canvas, gap: 8) == (staysPut ? nil : .lands(taken)))
        }
    }

    @Test func aDropWithNoRoomAtTheFloor_isRefused() {
        let tree = Fixture.tree(Fixture.row(1, 0.5, Fixture.leaf(a), Fixture.leaf(b)))
        let narrow = CGRect(x: 0, y: 0, width: 700, height: 400)
        #expect(tree.drop(new, at: .rootEdge(.left), in: narrow, gap: 8) == .refused)
        #expect(tree.drop(new, at: .edge(of: a, .up), in: narrow, gap: 8) == .refused)
        let tall = CGRect(x: 0, y: 0, width: 700, height: 800)
        #expect(
            tree.drop(new, at: .edge(of: a, .up), in: tall, gap: 8)
                == .lands(CGRect(x: 0, y: 0, width: 346, height: 396)))
    }

    @Test func aDropInALayoutAlreadyShortOfRoom_isRefused() {
        let tree = Fixture.tree(
            Fixture.row(1, 0.5, Fixture.leaf(a), Fixture.column(2, 0.5, Fixture.leaf(b), Fixture.leaf(c))))
        let short = CGRect(x: 0, y: 0, width: 600, height: 800)
        #expect(tree.drop(b, at: .edge(of: c, .down), in: short, gap: 8) == .refused)
    }

    @Test func aDropThatMovesNoPane_isNoDrop() {
        let tree = Fixture.tree(Fixture.row(1, 0.5, Fixture.leaf(a), Fixture.leaf(b)))
        let canvas = CGRect(x: 0, y: 0, width: 1000, height: 600)
        #expect(tree.drop(b, at: .edge(of: a, .right), in: canvas, gap: 8) == nil)
        #expect(tree.drop(b, at: .divider(SplitID(1)), in: canvas, gap: 8) == nil)
        #expect(tree.drop(b, at: .edge(of: b, .left), in: canvas, gap: 8) == nil)
        #expect(tree.drop(b, at: .edge(of: a, .left), in: canvas, gap: 8) != nil)
        let uneven = Fixture.tree(Fixture.row(1, 0.3, Fixture.leaf(a), Fixture.leaf(b)))
        #expect(uneven.drop(a, at: .divider(SplitID(1)), in: canvas, gap: 8) == nil, "a drop that only evens a run")
        #expect(uneven.drop(a, at: .edge(of: b, .left), in: canvas, gap: 8) == nil)
        let column = Fixture.tree(
            Fixture.row(1, 0.5, Fixture.column(2, 0.5, Fixture.leaf(a), Fixture.leaf(b)), Fixture.leaf(c)))
        #expect(column.drop(b, at: .divider(SplitID(1)), in: canvas, gap: 8) != nil, "the same order in another shape")
    }
}
