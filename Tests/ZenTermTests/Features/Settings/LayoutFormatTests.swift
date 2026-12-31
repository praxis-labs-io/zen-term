import XCTest

@testable import ZenTerm

final class LayoutFormatTests: XCTestCase {
    func test_number_trimsTrailingZeros() {
        XCTAssertEqual(LayoutFormat.number(0.82), "0.82")
        XCTAssertEqual(LayoutFormat.number(8), "8")
        XCTAssertEqual(LayoutFormat.number(0.3), "0.3")
        XCTAssertEqual(LayoutFormat.number(0.70), "0.7")
    }

    func test_parseNumber_rejectsNonNumericAndOutOfRange() {
        XCTAssertNil(LayoutFormat.parseNumber("abc", in: 0...64))
        XCTAssertNil(LayoutFormat.parseNumber("", in: 0...64))
        XCTAssertNil(LayoutFormat.parseNumber("99", in: 0...64))
        XCTAssertNil(LayoutFormat.parseNumber("-1", in: 0...64))
    }

    func test_parseNumber_acceptsInRange() {
        XCTAssertEqual(LayoutFormat.parseNumber("8", in: 0...64), 8)
        XCTAssertEqual(LayoutFormat.parseNumber(" 0.82 ", in: 0...1), 0.82)
    }

    func test_joinArgs_separatesWithASpace() {
        XCTAssertEqual(LayoutFormat.joinArgs(["-l", "--login"]), "-l --login")
    }

    func test_boolToken() {
        XCTAssertEqual(LayoutFormat.boolToken(true), "true")
        XCTAssertEqual(LayoutFormat.boolToken(false), "false")
    }

    func test_hideToolbarButtons_token_ordersByToolbarPosition() {
        XCTAssertEqual(
            LayoutFormat.hideToolbarButtonsToken([.scratch, .newTab, .bottomDrawer]),
            "new-tab,bottom-drawer,scratch")
        XCTAssertEqual(LayoutFormat.hideToolbarButtonsToken([]), "")
    }
}
