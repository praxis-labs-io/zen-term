import XCTest

@testable import PaneKit

final class PaneFloorTests: XCTestCase {
    private let gap = 8.0

    private func leaf(_ raw: Int) -> PaneNode { .leaf(PaneID(raw)) }

    func test_aPaneSplits_onlyWithRoomForTwoPanesAtTheFloorAndTheGap_andItsFloorAcross() {
        XCTAssertTrue(PaneFloor.hasRoomToSplit(width: 488, height: 160, on: .vertical, gap: gap))
        XCTAssertFalse(PaneFloor.hasRoomToSplit(width: 487, height: 160, on: .vertical, gap: gap))
        XCTAssertFalse(PaneFloor.hasRoomToSplit(width: 488, height: 159, on: .vertical, gap: gap))
        XCTAssertTrue(PaneFloor.hasRoomToSplit(width: 240, height: 328, on: .horizontal, gap: gap))
        XCTAssertFalse(PaneFloor.hasRoomToSplit(width: 240, height: 327, on: .horizontal, gap: gap))
        XCTAssertFalse(PaneFloor.hasRoomToSplit(width: 239, height: 328, on: .horizontal, gap: gap))
    }

    func test_bestFit_splitsTheLongerSide_orTheOneWithRoom() {
        XCTAssertEqual(PaneFloor.bestFitAxis(width: 1200, height: 800, gap: gap), .vertical)
        XCTAssertEqual(PaneFloor.bestFitAxis(width: 700, height: 800, gap: gap), .horizontal)
        XCTAssertEqual(PaneFloor.bestFitAxis(width: 800, height: 800, gap: gap), .vertical)
        XCTAssertEqual(PaneFloor.bestFitAxis(width: 480, height: 400, gap: gap), .horizontal, "too narrow for two")
        XCTAssertEqual(PaneFloor.bestFitAxis(width: 400, height: 300, gap: gap), .vertical, "no room on either")
    }

    func test_nestedSplits_sumTheirFloorsAlongTheAxis_andTakeTheLargerAcrossIt() {
        let stacked = PaneNode.split(id: SplitID(2), axis: .horizontal, ratio: 0.5, a: leaf(2), b: leaf(3))
        let root = PaneNode.split(id: SplitID(1), axis: .vertical, ratio: 0.9, a: leaf(1), b: stacked)

        XCTAssertEqual(root.minimumExtent(on: .vertical, gap: gap), 240 + gap + 240)
        XCTAssertEqual(root.minimumExtent(on: .horizontal, gap: gap), 160 + gap + 160)
        XCTAssertEqual(stacked.minimumExtent(on: .vertical, gap: gap), 240)
    }

    func test_aNewLayoutKeepsFloors_whenItFits_orAsksNoMoreThanALayoutAlreadyShortOfRoom() {
        let column = PaneNode.split(id: SplitID(1), axis: .horizontal, ratio: 0.5, a: leaf(1), b: leaf(2))
        let row = PaneNode.split(id: SplitID(2), axis: .vertical, ratio: 0.5, a: leaf(1), b: leaf(2))
        let flipped = PaneNode.split(id: SplitID(3), axis: .vertical, ratio: 0.5, a: leaf(2), b: leaf(1))

        XCTAssertTrue(row.keepsFloors(in: CGSize(width: 488, height: 328), gap: gap, replacing: column))
        XCTAssertFalse(row.keepsFloors(in: CGSize(width: 487, height: 328), gap: gap, replacing: column))
        XCTAssertTrue(flipped.keepsFloors(in: CGSize(width: 400, height: 328), gap: gap, replacing: row))
        XCTAssertFalse(column.keepsFloors(in: CGSize(width: 400, height: 300), gap: gap, replacing: row))
    }
}
