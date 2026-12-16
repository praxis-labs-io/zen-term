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

    func test_nestedSplits_sumTheirFloorsAlongTheAxis_andTakeTheLargerAcrossIt() {
        let stacked = PaneNode.split(id: SplitID(2), axis: .horizontal, ratio: 0.5, a: leaf(2), b: leaf(3))
        let root = PaneNode.split(id: SplitID(1), axis: .vertical, ratio: 0.9, a: leaf(1), b: stacked)

        XCTAssertEqual(root.minimumExtent(on: .vertical, gap: gap), 320 + gap + 320)
        XCTAssertEqual(root.minimumExtent(on: .horizontal, gap: gap), 240 + gap + 240)
        XCTAssertEqual(stacked.minimumExtent(on: .vertical, gap: gap), 320)
    }
}
