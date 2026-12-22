import CoreGraphics
import PaneKit
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
struct PaneMovingTests {
    private typealias Fixture = PaneLayoutFixture
    private let ids = SplitIDMint()
    private let a = Fixture.a
    private let b = Fixture.b
    private let c = Fixture.c
    private let d = Fixture.d
    private let e = Fixture.e
    private let third = 1.0 / 3

    private func cell(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> CGRect {
        Fixture.cell(x, y, width, height)
    }

    private func moving(_ leaf: PaneID, _ direction: Direction, in tree: PaneTree) -> PaneTree? {
        tree.moving(leaf, direction, frames: Fixture.frames(tree), newSplit: ids.mint)
    }

    @Test func aPaneBesideAPaneInItsRun_exchangesPlacesWithIt_andEachPlaceKeepsItsWeight() {
        let exchanged: [PaneID: CGRect] = [
            b: cell(0, 0, 0.5, 1), a: cell(0.5, 0, 0.2, 1), c: cell(0.7, 0, 0.3, 0.5), d: cell(0.7, 0.5, 0.3, 0.5),
        ]
        Fixture.expectFrames(moving(a, .right, in: Fixture.example(rowWeights: (5, 2, 3))), exchanged)
        Fixture.expectFrames(moving(b, .left, in: Fixture.example(rowWeights: (5, 2, 3))), exchanged)
    }

    @Test func cMovedDown_exchangesWithD_andEachPlaceKeepsItsWeight() {
        let exchanged: [PaneID: CGRect] = [
            a: cell(0, 0, third, 1), b: cell(third, 0, third, 1), d: cell(2 * third, 0, third, 0.2),
            c: cell(2 * third, 0.2, third, 0.8),
        ]
        Fixture.expectFrames(moving(c, .down, in: Fixture.example(top: 0.2)), exchanged)
        Fixture.expectFrames(moving(d, .up, in: Fixture.example(top: 0.2)), exchanged)
    }

    @Test func bMovedRight_entersTheColumn_betweenCAndD() {
        Fixture.expectFrames(
            moving(b, .right, in: Fixture.example()),
            [
                a: cell(0, 0, third, 1), c: cell(third, 0, 2 * third, third), b: cell(third, third, 2 * third, third),
                d: cell(third, 2 * third, 2 * third, third),
            ])
    }

    @Test(arguments: [0.2, 0.8])
    func bMovedRight_landsBesideTheNearerOfCAndD_onTheSideItsCenterIsOn(top: Double) {
        let fifteenth = 1.0 / 15
        let cHeight = top * 2 * third
        Fixture.expectFrames(
            moving(b, .right, in: Fixture.example(top: top)),
            [
                a: cell(0, 0, third, 1), c: cell(third, 0, 2 * third, cHeight),
                b: cell(third, cHeight, 2 * third, third),
                d: cell(third, cHeight + third, 2 * third, 10 * fifteenth - cHeight),
            ])
    }

    @Test func aPaneBeyondTheBranch_isNeverTheOneThePaneLandsBeside_evenWhenItIsNearer() throws {
        let seventh = 1.0 / 7
        let tree = Fixture.tree(
            Fixture.row(
                1, 0.3, .leaf(a), Fixture.row(2, 2 * seventh, Fixture.column(3, 0.5, .leaf(c), .leaf(d)), .leaf(e))))
        let tall = try #require(tree.root.frames(in: CGRect(x: 0, y: 0, width: 3000, height: 6000), gap: 0))
        #expect(nearestLeaf(from: a, frames: tall, direction: .right) == e)
        Fixture.expectFrames(
            tree.moving(a, .right, frames: tall, newSplit: ids.mint),
            [
                c: cell(0, 0, 2 * seventh, third), a: cell(0, third, 2 * seventh, third),
                d: cell(0, 2 * third, 2 * seventh, third), e: cell(2 * seventh, 0, 5 * seventh, 1),
            ])
    }

    @Test func cMovedLeft_leavesTheColumn_andSitsBetweenBAndTheColumnAtFullHeight() {
        Fixture.expectFrames(
            moving(c, .left, in: Fixture.example()),
            [a: cell(0, 0, 0.25, 1), b: cell(0.25, 0, 0.25, 1), c: cell(0.5, 0, 0.25, 1), d: cell(0.75, 0, 0.25, 1)])
    }

    @Test func aPaneLeavingItsRunTowardTheFarSide_sitsPastTheBranchItLeft() {
        let quarters: [PaneID: CGRect] = [
            a: cell(0, 0, 0.25, 1), b: cell(0.25, 0, 0.25, 1), d: cell(0.5, 0, 0.25, 1), c: cell(0.75, 0, 0.25, 1),
        ]
        Fixture.expectFrames(moving(c, .right, in: Fixture.example()), quarters)
        Fixture.expectFrames(
            moving(d, .right, in: Fixture.example()),
            [a: cell(0, 0, 0.25, 1), b: cell(0.25, 0, 0.25, 1), c: cell(0.5, 0, 0.25, 1), d: cell(0.75, 0, 0.25, 1)])
    }

    @Test func withNoRunOnThatAxisAboveIt_aPaneBecomesAFullMemberAtThatEdge() {
        Fixture.expectFrames(
            moving(c, .up, in: Fixture.example()),
            [
                c: cell(0, 0, 1, 0.5), a: cell(0, 0.5, third, 0.5), b: cell(third, 0.5, third, 0.5),
                d: cell(2 * third, 0.5, third, 0.5),
            ])
        Fixture.expectFrames(
            moving(d, .down, in: Fixture.example()),
            [
                a: cell(0, 0, third, 0.5), b: cell(third, 0, third, 0.5), c: cell(2 * third, 0, third, 0.5),
                d: cell(0, 0.5, 1, 0.5),
            ])
        Fixture.expectFrames(
            moving(a, .up, in: Fixture.example()),
            [
                a: cell(0, 0, 1, 0.5), b: cell(0, 0.5, 0.5, 0.5), c: cell(0.5, 0.5, 0.5, 0.25),
                d: cell(0.5, 0.75, 0.5, 0.25),
            ])
    }

    @Test func aPaneAlreadyAtThatEdge_staysPut() {
        #expect(moving(a, .left, in: Fixture.example()) == nil)
        let column = Fixture.tree(Fixture.column(1, 0.5, .leaf(a), .leaf(b)))
        #expect(moving(b, .down, in: column) == nil)
        #expect(moving(a, .up, in: column) == nil)
        for direction in [Direction.left, .right, .up, .down] {
            #expect(moving(a, direction, in: PaneTree(singleLeaf: a)) == nil)
        }
        #expect(moving(PaneID(77), .left, in: Fixture.example()) == nil)
    }

    @Test func aBranchNeighbor_takesNoPaneInWithoutFrames() {
        #expect(Fixture.example().moving(b, .right, frames: [:], newSplit: ids.mint) == nil)
    }

    @Test func focusStaysWhereItWas() {
        let tree = Fixture.tree(Fixture.example().root, focused: c)
        #expect(moving(c, .left, in: tree)?.focusedLeaf == c)
        #expect(moving(a, .right, in: tree)?.focusedLeaf == c)
    }

    @Test func nested_aPaneExchangesWithAPaneInTheInnerRow() {
        Fixture.expectFrames(
            moving(b, .right, in: Fixture.nested()),
            [
                a: cell(0, 0, third, 1), c: cell(third, 0, third / 2, 0.5), b: cell(0.5, 0, third / 2, 0.5),
                d: cell(third, 0.5, third, 0.5), e: cell(2 * third, 0, third, 1),
            ])
    }

    @Test func nested_aPaneAtTheEndOfTheInnerRow_joinsTheOuterRowBesideTheColumnItLeft() {
        Fixture.expectFrames(
            moving(c, .right, in: Fixture.nested()),
            [
                a: cell(0, 0, 0.25, 1), b: cell(0.25, 0, 0.25, 0.5), d: cell(0.25, 0.5, 0.25, 0.5),
                c: cell(0.5, 0, 0.25, 1), e: cell(0.75, 0, 0.25, 1),
            ])
        Fixture.expectFrames(
            moving(b, .left, in: Fixture.nested()),
            [
                a: cell(0, 0, 0.25, 1), b: cell(0.25, 0, 0.25, 1), c: cell(0.5, 0, 0.25, 0.5),
                d: cell(0.5, 0.5, 0.25, 0.5), e: cell(0.75, 0, 0.25, 1),
            ])
    }

    @Test func nested_aPaneEnteringTheColumn_joinsTheInnerRowOnTheSideItCameFrom() {
        let sixth = 1.0 / 6
        Fixture.expectFrames(
            moving(a, .right, in: Fixture.nested()),
            [
                a: cell(0, 0, sixth, 0.5), b: cell(sixth, 0, sixth, 0.5), c: cell(2 * sixth, 0, sixth, 0.5),
                d: cell(0, 0.5, 0.5, 0.5), e: cell(0.5, 0, 0.5, 1),
            ])
        let ninth = 1.0 / 9
        Fixture.expectFrames(
            moving(e, .left, in: Fixture.nested()),
            [
                a: cell(0, 0, third, 1), b: cell(third, 0, 2 * ninth, 0.5), c: cell(5 * ninth, 0, 2 * ninth, 0.5),
                e: cell(7 * ninth, 0, 2 * ninth, 0.5), d: cell(third, 0.5, 2 * third, 0.5),
            ])
    }

    @Test func nested_dMovedUp_entersTheInnerRowBetweenBAndC_andThatRowJoinsTheOuterRow() {
        let fifteenth = 1.0 / 15
        Fixture.expectFrames(
            moving(d, .up, in: Fixture.nested()),
            [
                a: cell(0, 0, 4 * fifteenth, 1), b: cell(4 * fifteenth, 0, 2 * fifteenth, 1),
                d: cell(6 * fifteenth, 0, 3 * fifteenth, 1), c: cell(9 * fifteenth, 0, 2 * fifteenth, 1),
                e: cell(11 * fifteenth, 0, 4 * fifteenth, 1),
            ])
    }

    @Test func nested_aPaneLeavingTheInnerRowUpOrDown_joinsTheColumnBesideTheRowItLeft() {
        Fixture.expectFrames(
            moving(b, .up, in: Fixture.nested()),
            [
                a: cell(0, 0, third, 1), b: cell(third, 0, third, third), c: cell(third, third, third, third),
                d: cell(third, 2 * third, third, third), e: cell(2 * third, 0, third, 1),
            ])
        Fixture.expectFrames(
            moving(b, .down, in: Fixture.nested()),
            [
                a: cell(0, 0, third, 1), c: cell(third, 0, third, third), b: cell(third, third, third, third),
                d: cell(third, 2 * third, third, third), e: cell(2 * third, 0, third, 1),
            ])
    }

    @Test func nested_aPaneAtTheEndOfTheColumn_becomesAFullWidthMemberAtThatEdge() {
        let sixth = 1.0 / 6
        Fixture.expectFrames(
            moving(d, .down, in: Fixture.nested()),
            [
                a: cell(0, 0, third, 0.5), b: cell(third, 0, sixth, 0.5), c: cell(0.5, 0, sixth, 0.5),
                e: cell(2 * third, 0, third, 0.5), d: cell(0, 0.5, 1, 0.5),
            ])
        Fixture.expectFrames(
            moving(a, .up, in: Fixture.nested()),
            [
                a: cell(0, 0, 1, 0.5), b: cell(0, 0.5, 0.25, 0.25), c: cell(0.25, 0.5, 0.25, 0.25),
                d: cell(0, 0.75, 0.5, 0.25), e: cell(0.5, 0.5, 0.5, 0.5),
            ])
    }

    @Test func nested_aPaneAtAnEdgeOfTheOuterRow_staysPut() {
        #expect(moving(a, .left, in: Fixture.nested()) == nil)
        #expect(moving(e, .right, in: Fixture.nested()) == nil)
    }
}
