import GhosttyKit
import XCTest

@testable import TerminalKit

final class GhosttyMouseShapeTests: XCTestCase {
    func test_textMapsToIBeam() {
        XCTAssertTrue(NSCursor.ghostty(GHOSTTY_MOUSE_SHAPE_TEXT) === NSCursor.iBeam)
    }

    func test_pointerMapsToPointingHand() {
        XCTAssertTrue(NSCursor.ghostty(GHOSTTY_MOUSE_SHAPE_POINTER) === NSCursor.pointingHand)
    }

    func test_notAllowedMapsToOperationNotAllowed() {
        XCTAssertTrue(
            NSCursor.ghostty(GHOSTTY_MOUSE_SHAPE_NOT_ALLOWED) === NSCursor.operationNotAllowed)
    }

    func test_horizontalResizeMapsToResizeLeftRight() {
        XCTAssertTrue(
            NSCursor.ghostty(GHOSTTY_MOUSE_SHAPE_EW_RESIZE) === NSCursor.resizeLeftRight)
    }

    func test_defaultMapsToArrow() {
        XCTAssertTrue(NSCursor.ghostty(GHOSTTY_MOUSE_SHAPE_DEFAULT) === NSCursor.arrow)
    }

    func test_unmappedShapeFallsBackToArrow() {
        XCTAssertTrue(NSCursor.ghostty(GHOSTTY_MOUSE_SHAPE_NWSE_RESIZE) === NSCursor.arrow)
    }
}
