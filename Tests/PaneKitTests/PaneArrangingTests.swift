import CoreGraphics
import PaneKit
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
struct PaneArrangingTests {
    private typealias Fixture = PaneLayoutFixture
    private let ids = SplitIDMint()
    private let a = Fixture.a
    private let b = Fixture.b
    private let c = Fixture.c
    private let d = Fixture.d
    private let e = Fixture.e
    private let third = 1.0 / 3
    private let sixth = 1.0 / 6

    private var uneven: PaneTree { Fixture.example(rowWeights: (5, 2, 3), top: 0.2) }

    private var unevenNested: PaneTree {
        Fixture.tree(
            Fixture.row(
                1, 0.5, .leaf(a),
                Fixture.row(
                    2, 0.8, Fixture.column(3, 0.3, Fixture.row(4, 0.75, .leaf(b), .leaf(c)), .leaf(d)), .leaf(e))))
    }

    private var nestedFrames: [PaneID: CGRect] {
        [
            a: cell(0, 0, third, 1), b: cell(third, 0, sixth, 0.5), c: cell(0.5, 0, sixth, 0.5),
            d: cell(third, 0.5, third, 0.5), e: cell(2 * third, 0, third, 1),
        ]
    }

    private func cell(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> CGRect {
        Fixture.cell(x, y, width, height)
    }

    @Test func flippingTheColumn_exchangesCAndD_andMirrorsTheirWeights() {
        Fixture.expectFrames(
            uneven.flippingRun(on: .horizontal, around: c, newSplit: ids.mint),
            [a: cell(0, 0, 0.5, 1), b: cell(0.5, 0, 0.2, 1), d: cell(0.7, 0, 0.3, 0.8), c: cell(0.7, 0.8, 0.3, 0.2)])
    }

    @Test func flippingTheRowFromC_makesTheOrderColumnBA_andMirrorsTheirWeights() {
        Fixture.expectFrames(
            uneven.flippingRun(on: .vertical, around: c, newSplit: ids.mint),
            [c: cell(0, 0, 0.3, 0.2), d: cell(0, 0.2, 0.3, 0.8), b: cell(0.3, 0, 0.2, 1), a: cell(0.5, 0, 0.5, 1)])
    }

    @Test func rotatingFromC_setsCAndDSideBySide() {
        Fixture.expectFrames(
            uneven.rotatingRun(of: c, newSplit: ids.mint),
            [a: cell(0, 0, 0.5, 1), b: cell(0.5, 0, 0.2, 1), c: cell(0.7, 0, 0.06, 1), d: cell(0.76, 0, 0.24, 1)])
    }

    @Test func rotatingFromA_stacksTheRowsMembers() {
        Fixture.expectFrames(
            Fixture.example(rowWeights: (5, 2, 3)).rotatingRun(of: a, newSplit: ids.mint),
            [a: cell(0, 0, 1, 0.5), b: cell(0, 0.5, 1, 0.2), c: cell(0, 0.7, 1, 0.15), d: cell(0, 0.85, 1, 0.15)])
    }

    @Test func equalizing_evensThePanesOwnRunAndNoOther() {
        Fixture.expectFrames(
            uneven.equalizingRun(of: c, newSplit: ids.mint),
            [a: cell(0, 0, 0.5, 1), b: cell(0.5, 0, 0.2, 1), c: cell(0.7, 0, 0.3, 0.5), d: cell(0.7, 0.5, 0.3, 0.5)])
        Fixture.expectFrames(
            uneven.equalizingRun(of: a, newSplit: ids.mint),
            [
                a: cell(0, 0, third, 1), b: cell(third, 0, third, 1), c: cell(2 * third, 0, third, 0.2),
                d: cell(2 * third, 0.2, third, 0.8),
            ])
    }

    @Test func equalizingAll_evensEveryRun() {
        Fixture.expectFrames(
            uneven.equalizingAllRuns(newSplit: ids.mint),
            [
                a: cell(0, 0, third, 1), b: cell(third, 0, third, 1), c: cell(2 * third, 0, third, 0.5),
                d: cell(2 * third, 0.5, third, 0.5),
            ])
        Fixture.expectFrames(unevenNested.equalizingAllRuns(newSplit: ids.mint), nestedFrames)
    }

    @Test(arguments: [(3, 0.25), (4, 5.0 / 12)])
    func atARealGap_equalizedPanesDifferByAFractionOfTheGap(members: Int, fractionOfGap: Double) throws {
        let gap = 8.0
        let panes = (1...members).map { PaneNode.leaf(PaneID($0)) }
        let leaningLeft = panes.dropFirst().enumerated().reduce(panes[0]) { chain, next in
            Fixture.row(next.offset + 1, 0.7, chain, next.element)
        }
        let equalized = try #require(Fixture.tree(leaningLeft).equalizingRun(of: a, newSplit: ids.mint))
        let frames = try #require(equalized.root.frames(in: Fixture.canvas, gap: gap))
        let widths = (1...members).compactMap { frames[PaneID($0)]?.width }
        let even = (Fixture.canvas.width - gap * Double(members - 1)) / Double(members)
        #expect(widths.count == members)
        #expect(abs(widths[0] - (widths.min() ?? 0) - fractionOfGap * gap) < 0.001)
        #expect(widths.allSatisfy { abs($0 - even) <= gap / 4 + 0.001 })
    }

    @Test func withNoMatchingRun_nothingChanges() {
        let single = PaneTree(singleLeaf: a)
        #expect(uneven.flippingRun(on: .horizontal, around: a, newSplit: ids.mint) == nil)
        #expect(single.flippingRun(on: .vertical, around: a, newSplit: ids.mint) == nil)
        #expect(single.rotatingRun(of: a, newSplit: ids.mint) == nil)
        #expect(single.equalizingRun(of: a, newSplit: ids.mint) == nil)
        #expect(single.equalizingAllRuns(newSplit: ids.mint) == nil)
        #expect(uneven.rotatingRun(of: PaneID(77), newSplit: ids.mint) == nil)
    }

    @Test func focusStaysWhereItWas() {
        let tree = Fixture.tree(uneven.root, focused: d)
        #expect(tree.flippingRun(on: .vertical, around: c, newSplit: ids.mint)?.focusedLeaf == d)
        #expect(tree.rotatingRun(of: c, newSplit: ids.mint)?.focusedLeaf == d)
        #expect(tree.equalizingRun(of: c, newSplit: ids.mint)?.focusedLeaf == d)
        #expect(tree.equalizingAllRuns(newSplit: ids.mint)?.focusedLeaf == d)
    }

    @Test func nested_flippingARow_takesTheNearestRowAboveThePane() {
        var inner = nestedFrames
        inner[b] = cell(0.5, 0, sixth, 0.5)
        inner[c] = cell(third, 0, sixth, 0.5)
        Fixture.expectFrames(Fixture.nested().flippingRun(on: .vertical, around: b, newSplit: ids.mint), inner)
        var outer = nestedFrames
        outer[a] = cell(2 * third, 0, third, 1)
        outer[e] = cell(0, 0, third, 1)
        Fixture.expectFrames(Fixture.nested().flippingRun(on: .vertical, around: d, newSplit: ids.mint), outer)
    }

    @Test func nested_flippingAColumnFromTheInnerRow_movesTheRowBelowD() {
        var flipped = nestedFrames
        flipped[d] = cell(third, 0, third, 0.5)
        flipped[b] = cell(third, 0.5, sixth, 0.5)
        flipped[c] = cell(0.5, 0.5, sixth, 0.5)
        Fixture.expectFrames(Fixture.nested().flippingRun(on: .horizontal, around: b, newSplit: ids.mint), flipped)
    }

    @Test func nested_rotating_turnsOnlyThePanesOwnRun() {
        var innerRow = nestedFrames
        innerRow[b] = cell(third, 0, third, 0.25)
        innerRow[c] = cell(third, 0.25, third, 0.25)
        Fixture.expectFrames(Fixture.nested().rotatingRun(of: b, newSplit: ids.mint), innerRow)
        var column = nestedFrames
        column[b] = cell(third, 0, third / 4, 1)
        column[c] = cell(third * 1.25, 0, third / 4, 1)
        column[d] = cell(0.5, 0, sixth, 1)
        Fixture.expectFrames(Fixture.nested().rotatingRun(of: d, newSplit: ids.mint), column)
    }

    @Test func nested_equalizingFromD_evensTheColumnAndNoOtherRun() {
        Fixture.expectFrames(
            unevenNested.equalizingRun(of: d, newSplit: ids.mint),
            [
                a: cell(0, 0, 0.5, 1), b: cell(0.5, 0, 0.3, 0.5), c: cell(0.8, 0, 0.1, 0.5),
                d: cell(0.5, 0.5, 0.4, 0.5),
                e: cell(0.9, 0, 0.1, 1),
            ])
    }
}
