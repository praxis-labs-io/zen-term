import ArgumentParser
import ControlProtocol
import XCTest

@testable import zen

final class WaitCommandTests: XCTestCase {
    func test_waitParsesItsPaneOutputAndTimeout() throws {
        let wait = try XCTUnwrap(
            try Zen.parseAsRoot(["wait", "34", "--output", "ready", "--timeout", "30"]) as? WaitCommand)
        XCTAssertEqual(wait.pane, 34)
        XCTAssertEqual(wait.output, "ready")
        XCTAssertEqual(wait.timeout, 30)

        let plain = try XCTUnwrap(try Zen.parseAsRoot(["wait", "34"]) as? WaitCommand)
        XCTAssertNil(plain.output)
        XCTAssertEqual(plain.timeout, 90)
    }

    func test_aTimeoutPastTheLongestWaitsTheLongest_andTheAnswerSaysItWasCapped() throws {
        let wait = try XCTUnwrap(try Zen.parseAsRoot(["wait", "34", "--timeout", "900"]) as? WaitCommand)
        XCTAssertEqual(wait.timeout, 900)
        XCTAssertEqual(WaitAnswer.seconds(900), ControlWire.longestPaneWait)
        let stopped = WaitResult(reason: .stopped, children: [])
        XCTAssertEqual(WaitAnswer.capping(stopped, asked: 900).timeoutCapped, ControlWire.longestPaneWait)
        XCTAssertNil(WaitAnswer.capping(stopped, asked: 30).timeoutCapped)
    }

    func test_childrenTakesThePlaceOfAPane() throws {
        let wait = try XCTUnwrap(try Zen.parseAsRoot(["wait", "--children", "all"]) as? WaitCommand)
        XCTAssertNil(wait.pane)
        XCTAssertEqual(wait.children, .all)
        XCTAssertEqual(Zen.exitCode(parsing: ["wait", "34", "--children", "any"]), 2)
        XCTAssertEqual(Zen.exitCode(parsing: ["wait", "--children", "some"]), 2)
        XCTAssertEqual(Zen.exitCode(parsing: ["wait", "--children", "all", "--output", "ready"]), 2)
        XCTAssertEqual(Zen.exitCode(parsing: ["wait", "--children", "any", "--output", "ready"]), 2)
    }

    func test_aLoginAnswerOutlastsTheLongestLoginAndEveryOtherVerbTheReplyWait() {
        XCTAssertEqual(ControlWire.answerWait(for: .paneClose), ControlWire.longestReplyWait)
        XCTAssertEqual(ControlWire.answerWait(for: .sshAskpass), ControlWire.longestLoginAnswer + 5)
        XCTAssertEqual(ControlClient.replyTimeout(for: .sshAskpass), ControlWire.longestLoginAnswer + 10)
    }

    func test_aMissingPaneOrATimeoutUnderASecondIsAUsageError() {
        XCTAssertEqual(Zen.exitCode(parsing: ["wait"]), 2)
        XCTAssertEqual(Zen.exitCode(parsing: ["wait", "34", "--timeout", "0"]), 2)
        XCTAssertEqual(Zen.exitCode(parsing: ["wait", "34", "--output", ""]), 2)
        XCTAssertEqual(Zen.exitCode(parsing: ["wait", "34", "--output", "built\nready"]), 2)
    }

    func test_urlWaitsOnAPane_aloneAndHeldByTheAppPastItsLongestWait() throws {
        let wait = try XCTUnwrap(try Zen.parseAsRoot(["wait", "login", "--url", "/callback"]) as? WaitCommand)
        XCTAssertEqual(wait.pane, .name("login"))
        XCTAssertEqual(wait.url, "/callback")
        XCTAssertEqual(Zen.exitCode(parsing: ["wait", "--children", "all", "--url", "/callback"]), 2)
        XCTAssertEqual(Zen.exitCode(parsing: ["wait", "34", "--output", "ready", "--url", "/callback"]), 2)
        XCTAssertEqual(Zen.exitCode(parsing: ["wait", "34", "--url", ""]), 2)
        XCTAssertEqual(ControlWire.answerWait(for: .pageWait), ControlWire.longestPaneWait + 5)
    }
}
