import CoreGraphics
import PaneKit
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
struct PanePlacingTests {
    private typealias Fixture = PaneLayoutFixture
    private let ids = SplitIDMint()
    private let a = Fixture.a
    private let b = Fixture.b
    private let c = Fixture.c
    private let d = Fixture.d
    private let e = Fixture.e
    private let new = Fixture.new

    private func cell(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> CGRect {
        Fixture.cell(x, y, width, height)
    }

    private func placing(_ leaf: PaneID, at slot: PaneSlot, in tree: PaneTree) -> PaneTree? {
        tree.placing(leaf, at: slot, newSplit: ids.mint)
    }

    @Test func aPaneEdge_givesTheNewPaneHalfOfThatPane_onThatSide() {
        let third = 1.0 / 3
        Fixture.expectFrames(
            placing(new, at: .edge(of: b, .right), in: Fixture.example()),
            [
                a: cell(0, 0, third, 1), b: cell(third, 0, third / 2, 1), new: cell(0.5, 0, third / 2, 1),
                c: cell(2 * third, 0, third, 0.5), d: cell(2 * third, 0.5, third, 0.5),
            ])
        Fixture.expectFrames(
            placing(new, at: .edge(of: a, .left), in: Fixture.example()),
            [
                new: cell(0, 0, third / 2, 1), a: cell(third / 2, 0, third / 2, 1), b: cell(third, 0, third, 1),
                c: cell(2 * third, 0, third, 0.5), d: cell(2 * third, 0.5, third, 0.5),
            ])
        Fixture.expectFrames(
            placing(new, at: .edge(of: c, .up), in: Fixture.example()),
            [
                a: cell(0, 0, third, 1), b: cell(third, 0, third, 1), new: cell(2 * third, 0, third, 0.25),
                c: cell(2 * third, 0.25, third, 0.25), d: cell(2 * third, 0.5, third, 0.5),
            ])
        Fixture.expectFrames(
            placing(new, at: .edge(of: d, .down), in: Fixture.example()),
            [
                a: cell(0, 0, third, 1), b: cell(third, 0, third, 1), c: cell(2 * third, 0, third, 0.5),
                d: cell(2 * third, 0.5, third, 0.25), new: cell(2 * third, 0.75, third, 0.25),
            ])
    }

    @Test func aDivider_takesThePaneIntoTheRun_betweenTheMembersItSeparates() {
        Fixture.expectFrames(
            placing(new, at: .divider(SplitID(2)), in: Fixture.example()),
            [
                a: cell(0, 0, 0.25, 1), b: cell(0.25, 0, 0.25, 1), new: cell(0.5, 0, 0.25, 1),
                c: cell(0.75, 0, 0.25, 0.5), d: cell(0.75, 0.5, 0.25, 0.5),
            ])
        Fixture.expectFrames(
            placing(new, at: .divider(SplitID(1)), in: Fixture.example()),
            [
                a: cell(0, 0, 0.25, 1), new: cell(0.25, 0, 0.25, 1), b: cell(0.5, 0, 0.25, 1),
                c: cell(0.75, 0, 0.25, 0.5), d: cell(0.75, 0.5, 0.25, 0.5),
            ])
        let third = 1.0 / 3
        Fixture.expectFrames(
            placing(new, at: .divider(SplitID(3)), in: Fixture.example()),
            [
                a: cell(0, 0, third, 1), b: cell(third, 0, third, 1), c: cell(2 * third, 0, third, third),
                new: cell(2 * third, third, third, third), d: cell(2 * third, 2 * third, third, third),
            ])
    }

    @Test func aPaneJoiningARunOfThree_takesAQuarter_andTheOthersKeepTheirProportions() {
        Fixture.expectFrames(
            placing(new, at: .divider(SplitID(2)), in: Fixture.example(rowWeights: (5, 2, 3))),
            [
                a: cell(0, 0, 0.375, 1), b: cell(0.375, 0, 0.15, 1), new: cell(0.525, 0, 0.25, 1),
                c: cell(0.775, 0, 0.225, 0.5), d: cell(0.775, 0.5, 0.225, 0.5),
            ])
    }

    @Test func aRootEdgeOnTheRootRunsAxis_joinsThatRunAtItsEnd() {
        Fixture.expectFrames(
            placing(new, at: .rootEdge(.left), in: Fixture.example()),
            [
                new: cell(0, 0, 0.25, 1), a: cell(0.25, 0, 0.25, 1), b: cell(0.5, 0, 0.25, 1),
                c: cell(0.75, 0, 0.25, 0.5), d: cell(0.75, 0.5, 0.25, 0.5),
            ])
        let atTheRight: [PaneID: CGRect] = [
            a: cell(0, 0, 0.25, 1), b: cell(0.25, 0, 0.25, 1), c: cell(0.5, 0, 0.25, 0.5),
            d: cell(0.5, 0.5, 0.25, 0.5), new: cell(0.75, 0, 0.25, 1),
        ]
        Fixture.expectFrames(placing(new, at: .rootEdge(.right), in: Fixture.example()), atTheRight)
        Fixture.expectFrames(placing(new, at: .rootEnd, in: Fixture.example()), atTheRight)
    }

    @Test func aRootEdgeAcrossTheRootRun_takesHalfTheLayoutAtFullWidth() {
        let third = 1.0 / 3
        Fixture.expectFrames(
            placing(new, at: .rootEdge(.up), in: Fixture.example()),
            [
                new: cell(0, 0, 1, 0.5), a: cell(0, 0.5, third, 0.5), b: cell(third, 0.5, third, 0.5),
                c: cell(2 * third, 0.5, third, 0.25), d: cell(2 * third, 0.75, third, 0.25),
            ])
        Fixture.expectFrames(
            placing(new, at: .rootEdge(.down), in: Fixture.example()),
            [
                a: cell(0, 0, third, 0.5), b: cell(third, 0, third, 0.5), c: cell(2 * third, 0, third, 0.25),
                d: cell(2 * third, 0.25, third, 0.25), new: cell(0, 0.5, 1, 0.5),
            ])
    }

    @Test func theRootEnd_isTheBottomOfAColumn_andTheRightOfOnePane() {
        let third = 1.0 / 3
        let column = Fixture.tree(Fixture.column(1, 0.5, .leaf(a), .leaf(b)))
        Fixture.expectFrames(
            placing(new, at: .rootEnd, in: column),
            [a: cell(0, 0, 1, third), b: cell(0, third, 1, third), new: cell(0, 2 * third, 1, third)])
        Fixture.expectFrames(
            placing(new, at: .rootEnd, in: PaneTree(singleLeaf: a)), [a: cell(0, 0, 0.5, 1), new: cell(0.5, 0, 0.5, 1)])
        Fixture.expectFrames(
            placing(new, at: .rootEdge(.up), in: PaneTree(singleLeaf: a)),
            [new: cell(0, 0, 1, 0.5), a: cell(0, 0.5, 1, 0.5)])
    }

    @Test func aPaneAlreadyInTheTree_leavesItsPlaceFirst_asClosingRemovesIt() {
        Fixture.expectFrames(
            placing(d, at: .rootEdge(.left), in: Fixture.example()),
            [d: cell(0, 0, 0.25, 1), a: cell(0.25, 0, 0.25, 1), b: cell(0.5, 0, 0.25, 1), c: cell(0.75, 0, 0.25, 1)])
        let third = 1.0 / 3
        Fixture.expectFrames(
            placing(c, at: .edge(of: a, .down), in: Fixture.example()),
            [
                a: cell(0, 0, third, 0.5), c: cell(0, 0.5, third, 0.5), b: cell(third, 0, third, 1),
                d: cell(2 * third, 0, third, 1),
            ])
    }

    @Test(arguments: [1, 2])
    func aPaneDroppedOnADividerBesideIt_staysBetweenItsNeighbors_atItsNewShare(split: Int) {
        let ninth = 1.0 / 9
        Fixture.expectFrames(
            placing(b, at: .divider(SplitID(split)), in: Fixture.example()),
            [
                a: cell(0, 0, 2 * ninth, 1), b: cell(2 * ninth, 0, 3 * ninth, 1), c: cell(5 * ninth, 0, 4 * ninth, 0.5),
                d: cell(5 * ninth, 0.5, 4 * ninth, 0.5),
            ])
    }

    @Test func inARowInsideAColumnInsideARow_eachDividerNamesItsOwnRun() {
        let third = 1.0 / 3
        let ninth = 1.0 / 9
        Fixture.expectFrames(
            placing(new, at: .divider(SplitID(4)), in: Fixture.nested()),
            [
                a: cell(0, 0, third, 1), b: cell(third, 0, ninth, 0.5), new: cell(4 * ninth, 0, ninth, 0.5),
                c: cell(5 * ninth, 0, ninth, 0.5), d: cell(third, 0.5, third, 0.5), e: cell(2 * third, 0, third, 1),
            ])
        Fixture.expectFrames(
            placing(new, at: .divider(SplitID(3)), in: Fixture.nested()),
            [
                a: cell(0, 0, third, 1), b: cell(third, 0, third / 2, third), c: cell(0.5, 0, third / 2, third),
                new: cell(third, third, third, third), d: cell(third, 2 * third, third, third),
                e: cell(2 * third, 0, third, 1),
            ])
        Fixture.expectFrames(
            placing(new, at: .divider(SplitID(2)), in: Fixture.nested()),
            [
                a: cell(0, 0, 0.25, 1), b: cell(0.25, 0, 0.125, 0.5), c: cell(0.375, 0, 0.125, 0.5),
                d: cell(0.25, 0.5, 0.25, 0.5), new: cell(0.5, 0, 0.25, 1), e: cell(0.75, 0, 0.25, 1),
            ])
        Fixture.expectFrames(
            placing(e, at: .divider(SplitID(4)), in: Fixture.nested()),
            [
                a: cell(0, 0, third, 1), b: cell(third, 0, 2 * ninth, 0.5), e: cell(5 * ninth, 0, 2 * ninth, 0.5),
                c: cell(7 * ninth, 0, 2 * ninth, 0.5), d: cell(third, 0.5, 2 * third, 0.5),
            ])
    }

    @Test func aSlotThatIsNotInTheTree_orNamesThePaneItself_changesNothing() {
        #expect(placing(new, at: .edge(of: PaneID(77), .left), in: Fixture.example()) == nil)
        #expect(placing(new, at: .divider(SplitID(77)), in: Fixture.example()) == nil)
        #expect(placing(b, at: .edge(of: b, .left), in: Fixture.example()) == nil)
        #expect(placing(a, at: .rootEdge(.left), in: PaneTree(singleLeaf: a)) == nil)
    }

    @Test func focusStaysWhereItWas() {
        let tree = Fixture.tree(Fixture.example().root, focused: c)
        #expect(placing(new, at: .rootEnd, in: tree)?.focusedLeaf == c)
        #expect(placing(c, at: .rootEdge(.left), in: tree)?.focusedLeaf == c)
    }

    @Test func theDividerBetweenTwoPanes_isTheOneThatSeparatesNeighboringMembers() {
        let tree = Fixture.example()
        #expect(tree.divider(between: a, and: b) == SplitID(1))
        #expect(tree.divider(between: b, and: a) == SplitID(1))
        #expect(tree.divider(between: b, and: c) == SplitID(2))
        #expect(tree.divider(between: b, and: d) == SplitID(2))
        #expect(tree.divider(between: c, and: d) == SplitID(3))
        #expect(tree.divider(between: a, and: c) == nil)
        #expect(tree.divider(between: a, and: a) == nil)
        #expect(tree.divider(between: a, and: new) == nil)
        #expect(Fixture.nested().divider(between: b, and: d) == SplitID(3))
        #expect(Fixture.nested().divider(between: d, and: e) == SplitID(2))
    }

    @Test func thePaneBeingPlacedMayAlreadySitBetweenTheTwo() {
        let tree = Fixture.tree(
            Fixture.row(1, 0.5, Fixture.leaf(a), Fixture.row(2, 0.5, Fixture.leaf(b), Fixture.leaf(c))))
        #expect(tree.divider(between: a, and: c) == nil)
        #expect(tree.divider(between: a, and: c, placing: b) == SplitID(1))
    }
}
