import AppKit
import XCTest

@testable import ZenTerm

@MainActor
final class DevAppIconTests: XCTestCase {
    func test_anUnbundledBuild_getsTheDevIcon() {
        XCTAssertNotNil(AppDelegate.devIcon(for: URL(fileURLWithPath: "/repo/.build/debug")))
    }

    func test_anAppBundle_keepsItsOwnIcon() {
        XCTAssertNil(AppDelegate.devIcon(for: URL(fileURLWithPath: "/Applications/ZenTerm.app")))
    }
}
