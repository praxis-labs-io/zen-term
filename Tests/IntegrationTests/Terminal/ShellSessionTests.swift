import XCTest

@testable import TerminalKit

final class ShellSessionTests: XCTestCase {
    func test_leaderChildrenIgnoresOrdinaryHelperSubprocesses() throws {
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        helper.arguments = ["30"]
        try helper.run()
        defer { helper.terminate() }

        XCTAssertNotEqual(
            getsid(helper.processIdentifier), helper.processIdentifier,
            "a Foundation helper unexpectedly leads a session")
        XCTAssertFalse(
            ShellSession.leaderChildren().contains(helper.processIdentifier),
            "leaderChildren claimed a plain helper subprocess")
    }
}
