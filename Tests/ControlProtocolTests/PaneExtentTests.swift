import ControlProtocol
import XCTest

final class PaneExtentTests: XCTestCase {
    func test_aNumberIsAFraction_andASuffixedNumberIsPoints() {
        XCTAssertEqual(PaneExtent("0.25"), .fraction(0.25))
        XCTAssertEqual(PaneExtent("440pt"), .points(440))
        XCTAssertEqual(PaneExtent("812.5pt"), .points(812.5))
        for text in ["", "pt", "wide", "440px", "440 pt", "nanpt", "inf"] {
            XCTAssertNil(PaneExtent(text), text)
        }
    }

    func test_aFractionIsAboveZeroAndAtMostOne_andPointsAreAboveZero() {
        XCTAssertTrue(PaneExtent.fraction(1).isValid)
        XCTAssertTrue(PaneExtent.points(5000).isValid)
        for extent in [PaneExtent.fraction(0), .fraction(1.5), .points(0), .points(-3)] {
            XCTAssertFalse(extent.isValid, "\(extent)")
        }
    }

    func test_onTheWire_aFractionIsANumber_andPointsAString() throws {
        let fraction = ControlRequest(id: 1, cmd: .paneResize, args: ControlArgs(pane: 3, width: .fraction(0.25)))
        let points = ControlRequest(id: 2, cmd: .pageOpen, args: ControlArgs(address: "x", height: .points(440)))

        XCTAssertTrue(String(decoding: try ControlWire.line(fraction), as: UTF8.self).contains(#""width":0.25"#))
        XCTAssertTrue(String(decoding: try ControlWire.line(points), as: UTF8.self).contains(#""height":"440pt""#))
        XCTAssertEqual(try ControlRequest.decode(ControlWire.line(fraction)).get(), fraction)
        XCTAssertEqual(try ControlRequest.decode(ControlWire.line(points)).get(), points)
    }

    func test_aStringThatIsNotPointsIsABadRequest() {
        for size in [#""0.25""#, #""440px""#] {
            let line = Data(#"{"v":1,"id":4,"cmd":"pane.resize","args":{"pane":3,"width":\#(size)}}"#.utf8)
            guard case .failure(let rejection) = ControlRequest.decode(line) else {
                return XCTFail("\(size) decoded")
            }
            XCTAssertEqual(rejection.error.code, .badRequest)
        }
    }
}
