import PaneKit
import XCTest

final class DividerMoveTests: XCTestCase {
    private let gap = 8.0
    private let outer = SplitID(1)
    private let inner = SplitID(2)

    private func leaf(_ raw: Int) -> PaneNode { .leaf(PaneID(raw)) }

    private func tree(_ root: PaneNode) -> PaneTree { PaneTree(root: root, focusedLeaf: PaneID(1)) }

    private func pairOnTheRight(ratio: Double = 0.5, axis: SplitAxis = .vertical) -> PaneTree {
        tree(
            .split(
                id: outer, axis: axis, ratio: ratio, a: leaf(1),
                b: .split(id: inner, axis: axis, ratio: 0.5, a: leaf(2), b: leaf(3))))
    }

    private func pairOnTheLeft() -> PaneTree {
        tree(
            .split(
                id: outer, axis: .vertical, ratio: 0.5,
                a: .split(id: inner, axis: .vertical, ratio: 0.5, a: leaf(1), b: leaf(2)), b: leaf(3)))
    }

    private func extents(_ tree: PaneTree, extent: Double) throws -> (outer: Double, inner: Double, innerRatio: Double)
    {
        let outerShown = try XCTUnwrap(tree.shownSplit(outer, extent: extent, gap: gap))
        let innerShown = try XCTUnwrap(tree.shownSplit(inner, extent: extent, gap: gap))
        return (outerShown.ratio * outerShown.extent, innerShown.extent, innerShown.ratio)
    }

    func test_anOuterDivider_stopsWhereANestedPaneMeetsItsFloor() throws {
        let tree = pairOnTheRight()

        let right = try XCTUnwrap(tree.movingDivider(of: outer, to: 0.99, extent: 2000, gap: gap))
        XCTAssertEqual(try extents(right, extent: 2000).inner, 320 + gap + 320, accuracy: 1e-9)
        let left = try XCTUnwrap(tree.movingDivider(of: outer, to: 0.01, extent: 2000, gap: gap))
        XCTAssertEqual(try extents(left, extent: 2000).outer, 320 + gap / 2, accuracy: 1e-9)
        XCTAssertEqual(
            tree.movingDivider(of: outer, to: 0.4, extent: 2000, gap: gap)?.ratio(of: outer) ?? 0, 0.4, accuracy: 1e-9)
    }

    func test_aDividerBetweenTwoPanesAtTheirFloors_takesRoomFromThePanePastThem() throws {
        let tree = pairOnTheRight()
        XCTAssertEqual(try extents(tree, extent: 1232).inner, 648, accuracy: 1e-9)

        let moved = try XCTUnwrap(tree.movingDivider(of: inner, to: 0.5 - 100 / 648, extent: 1232, gap: gap))

        let after = try extents(moved, extent: 1232)
        XCTAssertEqual(after.inner, 748, accuracy: 1e-9)
        XCTAssertEqual(after.innerRatio * after.inner - gap / 2, 320, accuracy: 1e-9)
    }

    func test_aPushedPane_stopsWhenThePanePastItMeetsItsFloor() throws {
        let moved = try XCTUnwrap(pairOnTheRight().movingDivider(of: inner, to: -5, extent: 1232, gap: gap))

        XCTAssertEqual(try extents(moved, extent: 1232).outer - gap / 2, 320, accuracy: 1e-9)
        XCTAssertNil(moved.movingDivider(of: inner, to: -5, extent: 1232, gap: gap))
    }

    func test_aDividerPushesTheOtherWay_andDownAStack() throws {
        let right = try XCTUnwrap(pairOnTheLeft().movingDivider(of: inner, to: 5, extent: 1232, gap: gap))
        XCTAssertEqual(1232 - (try extents(right, extent: 1232)).outer - gap / 2, 320, accuracy: 1e-9)

        let up = try XCTUnwrap(
            pairOnTheRight(axis: .horizontal).movingDivider(of: inner, to: -5, extent: 870, gap: gap))
        XCTAssertEqual(try extents(up, extent: 870).outer - gap / 2, 240, accuracy: 1e-9)
    }

    func test_aDividerWithRoomOnBothSides_leavesTheOuterRatioAsStored() throws {
        let moved = try XCTUnwrap(
            pairOnTheRight(ratio: 0.1).movingDivider(of: inner, to: 0.4, extent: 2000, gap: gap))

        XCTAssertEqual(moved.ratio(of: outer), 0.1)
    }

    func test_aDividerPushedThroughAStack_keepsTheDividerOnItsFarSide() throws {
        let far = SplitID(3)
        let stack = PaneNode.split(
            id: SplitID(4), axis: .horizontal, ratio: 0.5,
            a: .split(id: inner, axis: .vertical, ratio: 0.5, a: leaf(2), b: leaf(3)), b: leaf(4))
        let tree = tree(
            .split(
                id: outer, axis: .vertical, ratio: 0.5, a: leaf(1),
                b: .split(id: far, axis: .vertical, ratio: 0.6, a: stack, b: leaf(5))))
        func farDivider(_ tree: PaneTree) throws -> Double {
            let shown = try XCTUnwrap(tree.shownSplit(far, extent: 2000, gap: gap))
            return 2000 - shown.extent * (1 - shown.ratio)
        }

        let moved = try XCTUnwrap(tree.movingDivider(of: inner, to: 0.1, extent: 2000, gap: gap))

        XCTAssertLessThan(try extents(moved, extent: 2000).outer, try extents(tree, extent: 2000).outer - 1)
        XCTAssertEqual(try farDivider(moved), try farDivider(tree), accuracy: 1e-9)
    }

    func test_nothingMoves_whenTheFloorsDoNotFit_orTheSplitIsMissing() {
        XCTAssertNil(pairOnTheRight().movingDivider(of: inner, to: 0.4, extent: 975, gap: gap))
        XCTAssertNil(pairOnTheRight().shownSplit(inner, extent: 975, gap: gap))
        XCTAssertNotNil(pairOnTheRight().shownSplit(inner, extent: 976, gap: gap))
        XCTAssertNil(pairOnTheRight().movingDivider(of: SplitID(9), to: 0.4, extent: 2000, gap: gap))
    }
}
