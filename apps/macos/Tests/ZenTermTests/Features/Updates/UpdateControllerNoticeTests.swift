import XCTest

@testable import ZenTerm

@MainActor
final class UpdateControllerNoticeTests: XCTestCase {
    func test_inertNotice_fitsTheToastWrapColumn() throws {
        for line in try XCTUnwrap(UpdateController.inertNotice.message).split(separator: "\n") {
            let width = (String(line) as NSString)
                .size(withAttributes: [.font: ToastView.messageFont]).width
            XCTAssertLessThanOrEqual(
                width, ToastView.messageMaxWidth,
                "wraps at \(Int(width))pt > \(Int(ToastView.messageMaxWidth))pt: \(line)")
        }
    }
}
