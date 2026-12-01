import XCTest

@testable import ZenTerm

final class ZenUpdateDriverBulletTests: XCTestCase {
    func test_bullets_stripsDashAndAsteriskMarkers() {
        XCTAssertEqual(
            ZenUpdateDriver.bullets(from: "- Faster startup\n* Fixes the reorder bug"),
            ["Faster startup", "Fixes the reorder bug"])
    }

    func test_bullets_dropsBlankLines() {
        XCTAssertEqual(
            ZenUpdateDriver.bullets(from: "- one\n\n  \n- two"),
            ["one", "two"])
    }

    func test_bullets_dropsUnmarkedLinesAndHeaders() {
        XCTAssertEqual(
            ZenUpdateDriver.bullets(from: "## Requirements\nmacOS 14 or later.\n- The real bullet"),
            ["The real bullet"])
    }

    func test_bullets_capsAtSix() {
        let many = (1...10).map { "- item \($0)" }.joined(separator: "\n")
        XCTAssertEqual(ZenUpdateDriver.bullets(from: many).count, 6)
    }

    func test_bullets_nilDescription_isEmpty() {
        XCTAssertEqual(ZenUpdateDriver.bullets(from: nil), [])
    }
}
