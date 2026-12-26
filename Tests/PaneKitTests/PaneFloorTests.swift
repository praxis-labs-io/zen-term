import XCTest

@testable import PaneKit

final class PaneFloorTests: XCTestCase {
    private let gap = 8.0

    private func leaf(_ raw: Int) -> PaneNode { .leaf(PaneID(raw)) }

    func test_aPaneSplits_onlyWithRoomForTwoPanesAtTheFloorAndTheGap_andItsFloorAcross() {
        XCTAssertTrue(PaneFloor.hasRoomToSplit(width: 648, height: 240, on: .vertical, gap: gap))
        XCTAssertFalse(PaneFloor.hasRoomToSplit(width: 647, height: 240, on: .vertical, gap: gap))
        XCTAssertFalse(PaneFloor.hasRoomToSplit(width: 648, height: 239, on: .vertical, gap: gap))
        XCTAssertTrue(PaneFloor.hasRoomToSplit(width: 320, height: 488, on: .horizontal, gap: gap))
        XCTAssertFalse(PaneFloor.hasRoomToSplit(width: 320, height: 487, on: .horizontal, gap: gap))
        XCTAssertFalse(PaneFloor.hasRoomToSplit(width: 319, height: 488, on: .horizontal, gap: gap))
    }

    func test_bestFit_splitsTheLongerSide_orTheOneWithRoom() {
        XCTAssertEqual(PaneFloor.bestFitAxis(width: 1200, height: 800, gap: gap), .vertical)
        XCTAssertEqual(PaneFloor.bestFitAxis(width: 700, height: 800, gap: gap), .horizontal)
        XCTAssertEqual(PaneFloor.bestFitAxis(width: 800, height: 800, gap: gap), .vertical)
        XCTAssertEqual(PaneFloor.bestFitAxis(width: 600, height: 500, gap: gap), .horizontal, "too narrow for two")
        XCTAssertEqual(PaneFloor.bestFitAxis(width: 500, height: 400, gap: gap), .vertical, "no room on either")
    }

    func test_nestedSplits_sumTheirFloorsAlongTheAxis_andTakeTheLargerAcrossIt() {
        let stacked = PaneNode.split(id: SplitID(2), axis: .horizontal, ratio: 0.5, a: leaf(2), b: leaf(3))
        let root = PaneNode.split(id: SplitID(1), axis: .vertical, ratio: 0.9, a: leaf(1), b: stacked)

        XCTAssertEqual(root.minimumExtent(on: .vertical, gap: gap), 320 + gap + 320)
        XCTAssertEqual(root.minimumExtent(on: .horizontal, gap: gap), 240 + gap + 240)
        XCTAssertEqual(stacked.minimumExtent(on: .vertical, gap: gap), 320)
    }

    func test_aNewLayoutKeepsFloors_whenItFits_orAsksNoMoreThanALayoutAlreadyShortOfRoom() {
        let column = PaneNode.split(id: SplitID(1), axis: .horizontal, ratio: 0.5, a: leaf(1), b: leaf(2))
        let row = PaneNode.split(id: SplitID(2), axis: .vertical, ratio: 0.5, a: leaf(1), b: leaf(2))
        let flipped = PaneNode.split(id: SplitID(3), axis: .vertical, ratio: 0.5, a: leaf(2), b: leaf(1))

        XCTAssertTrue(row.keepsFloors(in: CGSize(width: 648, height: 488), gap: gap, replacing: column))
        XCTAssertFalse(row.keepsFloors(in: CGSize(width: 647, height: 488), gap: gap, replacing: column))
        XCTAssertTrue(flipped.keepsFloors(in: CGSize(width: 500, height: 488), gap: gap, replacing: row))
        XCTAssertFalse(column.keepsFloors(in: CGSize(width: 500, height: 400), gap: gap, replacing: row))
    }
}
