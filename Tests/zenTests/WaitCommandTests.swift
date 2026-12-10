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

    func test_theReplyDeadlineOutlastsTheTimeoutAndTheAppsOwnMargin() {
        XCTAssertEqual(ControlWire.answerWait(for: .paneClose, ControlArgs(pane: 34)), ControlWire.longestReplyWait)
        XCTAssertEqual(ControlWire.answerWait(for: .paneRun, ControlArgs(cmd: "claude")), ControlWire.longestReplyWait)
        XCTAssertEqual(ControlWire.answerWait(for: .paneRun, ControlArgs(cmd: "claude", timeout: 400, wait: true)), 465)
        XCTAssertEqual(ControlWire.answerWait(for: .sshAskpass, ControlArgs()), ControlWire.longestLoginAnswer + 5)
        XCTAssertEqual(ControlClient.replyTimeout(for: .sshAskpass, ControlArgs()), ControlWire.longestLoginAnswer + 10)
    }

    func test_aMissingPaneOrATimeoutUnderASecondIsAUsageError() {
        XCTAssertEqual(Zen.exitCode(parsing: ["wait"]), 2)
        XCTAssertEqual(Zen.exitCode(parsing: ["wait", "34", "--timeout", "0"]), 2)
        XCTAssertEqual(Zen.exitCode(parsing: ["wait", "34", "--output", ""]), 2)
        XCTAssertEqual(Zen.exitCode(parsing: ["wait", "34", "--output", "built\nready"]), 2)
    }
}
