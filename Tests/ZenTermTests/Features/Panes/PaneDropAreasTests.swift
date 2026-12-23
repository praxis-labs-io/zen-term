import CoreGraphics
import PaneKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

// A layout 1000 by 600 with a gap of 8: a beside a column that holds b over c.
@Suite(.leakChecked)
struct PaneDropAreasTests {
    private let a = PaneID(1)
    private let b = PaneID(2)
    private let c = PaneID(3)
    private let layout = CGRect(x: 0, y: 0, width: 1000, height: 600)
    private let line = InsertionLine.thickness

    private var areas: PaneDropAreas {
        let column = PaneNode.split(id: SplitID(2), axis: .horizontal, ratio: 0.5, a: .leaf(b), b: .leaf(c))
        let tree = PaneTree(
            root: .split(id: SplitID(1), axis: .vertical, ratio: 0.5, a: .leaf(a), b: column), focusedLeaf: a)
        return PaneDropAreas(layout: layout, frames: tree.root.frames(in: layout, gap: 8) ?? [:], tree: tree)
    }

    private func mark(_ slot: PaneSlot, _ drop: PaneDrop = .lands(.zero)) -> PaneDropMark? {
        areas.mark(of: slot, drop, swapLabel: { "Swaps With \($0.raw)" })
    }

    @Test func theFixtureDrawsWhatTheTestsAssume() {
        #expect(areas.frames[a] == CGRect(x: 0, y: 0, width: 496, height: 600))
        #expect(areas.frames[b] == CGRect(x: 504, y: 0, width: 496, height: 296))
        #expect(areas.frames[c] == CGRect(x: 504, y: 304, width: 496, height: 296))
    }

    @Test(arguments: [
        (Direction.left, CGRect(x: 504, y: 0, width: 248, height: 296)),
        (.right, CGRect(x: 752, y: 0, width: 248, height: 296)),
        (.up, CGRect(x: 504, y: 0, width: 496, height: 148)),
        (.down, CGRect(x: 504, y: 148, width: 496, height: 148)),
    ])
    func anEdgeOfAPaneIsTheHalfOfThatPaneOnThatSide_insideIt_withNoLabel(_ side: Direction, half: CGRect) throws {
        #expect(mark(.edge(of: b, side)) == PaneDropMark(shape: .area(half)))
        #expect(try #require(areas.frames[b]).contains(half))
    }

    @Test func aSwapIsTheWholeTargetPane_namedByItsLabel() {
        #expect(mark(.swap(with: c)) == PaneDropMark(shape: .area(areas.frames[c] ?? .zero), label: "Swaps With 3"))
    }

    @Test func aDividerIsALineInTheMiddleOfItsGap_asLongAsTheDivider_withNoLabel() {
        let upright = CGRect(x: 500 - line / 2, y: 0, width: line, height: 600)
        #expect(mark(.divider(SplitID(1))) == PaneDropMark(shape: .line(upright)))
        let level = CGRect(x: 504, y: 300 - line / 2, width: 496, height: line)
        #expect(mark(.divider(SplitID(2))) == PaneDropMark(shape: .line(level)))
        for pane in [a, b, c] {
            #expect(areas.frames[pane]?.intersects(upright) == false)
            #expect(areas.frames[pane]?.intersects(level) == false)
        }
    }

    @Test(arguments: [
        (Direction.left, CGRect(x: 0, y: 0, width: 2, height: 600)),
        (.right, CGRect(x: 998, y: 0, width: 2, height: 600)),
        (.up, CGRect(x: 0, y: 0, width: 1000, height: 2)),
        (.down, CGRect(x: 0, y: 598, width: 1000, height: 2)),
    ])
    func anEdgeOfTheLayoutIsALineAlongThatWholeEdge_insideTheLayout_withNoLabel(_ side: Direction, edge: CGRect) {
        #expect(line == 2)
        #expect(mark(.rootEdge(side)) == PaneDropMark(shape: .line(edge)))
        #expect(layout.contains(edge))
    }

    @Test func anEdgeOfALayoutBesideOpenDrawersStaysInsideTheLayout() {
        let beside = CGRect(x: 0, y: 0, width: 700, height: 400)
        let areas = PaneDropAreas(layout: beside, frames: [:], tree: areas.tree)
        #expect(areas.shape(of: .rootEdge(.down)) == .line(CGRect(x: 0, y: 398, width: 700, height: 2)))
        #expect(areas.shape(of: .rootEdge(.right)) == .line(CGRect(x: 698, y: 0, width: 2, height: 400)))
    }

    @Test(arguments: [PaneSlot.edge(of: PaneID(2), .left), .divider(SplitID(1)), .rootEdge(.down)])
    func aRefusedDropKeepsItsShape_inTheRefusedTone_withTheReasonAsItsLabel(_ slot: PaneSlot) throws {
        let taken = try #require(mark(slot))
        let refused = try #require(mark(slot, .refused))
        #expect(refused.shape == taken.shape)
        #expect(refused.tone == .refused && taken.tone == .takes)
        #expect(refused.label == "No Room")
    }

    @Test func aSlotTheLayoutDoesNotDrawHasNoMark() {
        #expect(mark(.rootEnd) == nil)
        #expect(mark(.edge(of: PaneID(9), .left)) == nil)
        #expect(mark(.swap(with: PaneID(9))) == nil)
        #expect(mark(.divider(SplitID(9))) == nil)
    }

    @Test func aDrawerIsABarAlongItsEdgeOfTheTab_labeledOnBothEdges() {
        let tab = CGRect(x: 0, y: 0, width: 1000, height: 600)
        let thickness = PaneDropAreas.barThickness
        #expect(
            PaneDropAreas.bar(.bottom, in: tab, label: "Bottom Drawer")
                == PaneDropMark(
                    shape: .bar(CGRect(x: 0, y: 600 - thickness, width: 1000, height: thickness), .bottom),
                    label: "Bottom Drawer"))
        #expect(
            PaneDropAreas.bar(.right, in: tab, label: "Swaps With htop")
                == PaneDropMark(
                    shape: .bar(CGRect(x: 1000 - thickness, y: 0, width: thickness, height: 600), .right),
                    label: "Swaps With htop"))
        #expect(thickness > 2 * line, "a bar that thin reads as an insertion line")
    }
}
