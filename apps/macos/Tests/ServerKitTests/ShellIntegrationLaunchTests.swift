import ServerKit
import XCTest
import ZenTermCore

final class ShellIntegrationLaunchTests: XCTestCase {
    func test_aZenTermStartedFromAnotherZenTermsPane_dropsThatAppsBinariesFromEveryPathList() {
        let outer = "/Applications/ZenTerm.app/Contents/MacOS"
        let own = "/repo/.build/out/Products/Debug"
        let environment = [
            "PATH": "/usr/bin:/opt/zen/bin:\(outer):/bin",
            "__MISE_ORIG_PATH": "/usr/bin:\(outer)",
            "GHOSTTY_BIN_DIR": outer,
            "HOME": "/Users/me",
        ]

        XCTAssertEqual(
            ShellIntegrationLaunch.environmentWithoutLaunchingApp(in: environment, own: own),
            ["PATH": "/usr/bin:/opt/zen/bin:/bin", "__MISE_ORIG_PATH": "/usr/bin", "GHOSTTY_BIN_DIR": own])
    }

    func test_aZenTermStartedFromItsOwnPaneOrWithNoAppFolder_keepsItsEnvironment() {
        let own = "/Applications/ZenTerm.app/Contents/MacOS"
        let path = "/usr/bin:/opt/zen/bin:\(own)"
        func removed(_ environment: [String: String]) -> [String: String] {
            ShellIntegrationLaunch.environmentWithoutLaunchingApp(in: environment, own: own)
        }

        XCTAssertEqual(removed(["PATH": path]), [:])
        XCTAssertEqual(removed(["PATH": path, "GHOSTTY_BIN_DIR": own]), [:])
        XCTAssertEqual(removed(["PATH": path, "MANPATH": ":/opt/man", "GHOSTTY_BIN_DIR": ""]), [:])
    }
}
