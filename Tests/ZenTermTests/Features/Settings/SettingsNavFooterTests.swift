import AppKit
import XCTest

@testable import ZenTerm

final class SettingsNavFooterTests: WindowTestCase {
    private func width(_ text: String) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: SettingsOverlay.versionFont]).width
    }

    /// Versions are literal: under xctest the bundle reports the test runner's version.
    func test_versionLine_fitsTheNavColumn_forEveryVersionShapeWeShip() {
        for version in ["0.1.0", "0.1.0+7", "0.0.0+121", "0.0.0+src", "0.10.12+123", "1.0.0-beta.1"] {
            let text = "v\(version)"
            XCTAssertLessThanOrEqual(
                width(text), SettingsOverlay.versionMaxWidth,
                "\"\(text)\" renders \(width(text))pt into a \(SettingsOverlay.versionMaxWidth)pt column")
        }
    }

    func test_versionLine_isBareVersion_notTheWordmark() {
        XCTAssertTrue(
            SettingsOverlay.versionText.hasPrefix("v"),
            "the footer shows the bare version — \(SettingsOverlay.versionText)")
        XCTAssertFalse(
            SettingsOverlay.versionText.contains("ZenTerm"),
            "'ZenTerm v<version>' overflows the nav on every dev build")
    }
}
