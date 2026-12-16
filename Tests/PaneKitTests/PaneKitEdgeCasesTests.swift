import CoreGraphics
import XCTest

@testable import PaneKit

final class PaneKitEdgeCasesTests: XCTestCase {
    func test_paneDiff_preservesInputOrder() {
        let diff = paneDiff(from: [PaneID(3), PaneID(1), PaneID(2)], to: [PaneID(2), PaneID(1), PaneID(4)])
        XCTAssertEqual(diff.created, [PaneID(4)], "created follows the NEW list's order")
        XCTAssertEqual(diff.removed, [PaneID(3)], "removed follows the OLD list's order")
        XCTAssertEqual(diff.retained, [PaneID(2), PaneID(1)], "retained follows the NEW list's order, not sorted")
    }

    func test_paneDiff_emptyToNonEmpty_isAllCreated() {
        let diff = paneDiff(from: [], to: [PaneID(1), PaneID(2)])
        XCTAssertEqual(diff.created, [PaneID(1), PaneID(2)])
        XCTAssertTrue(diff.removed.isEmpty)
        XCTAssertTrue(diff.retained.isEmpty)
    }

    func test_nearestLeaf_findsPartiallyOverlappingNeighborBelow() {
        let frames: [PaneID: CGRect] = [
            PaneID(1): CGRect(x: 0, y: 0, width: 100, height: 100),
            PaneID(2): CGRect(x: 60, y: 120, width: 100, height: 100),
        ]
        XCTAssertEqual(nearestLeaf(from: PaneID(1), frames: frames, direction: .down), PaneID(2))
        XCTAssertEqual(nearestLeaf(from: PaneID(2), frames: frames, direction: .up), PaneID(1))
    }

    func test_nearestLeaf_prefersTheMoreAlignedOfTwoCandidates() {
        let frames: [PaneID: CGRect] = [
            PaneID(1): CGRect(x: 0, y: 0, width: 100, height: 100),
            PaneID(2): CGRect(x: 10, y: 120, width: 100, height: 100),
            PaneID(3): CGRect(x: 400, y: 120, width: 100, height: 100),
        ]
        XCTAssertEqual(nearestLeaf(from: PaneID(1), frames: frames, direction: .down), PaneID(2))
    }
}
