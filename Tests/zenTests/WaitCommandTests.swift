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

    func test_waitOnAWebPaneWithoutURLSendsPageWaitWithNilURLAndAnswersMessageExit6() throws {
        let command = try XCTUnwrap(try Zen.parseAsRoot(["wait", "options", "--timeout", "120"]) as? WaitCommand)
        XCTAssertEqual(command.pane, .name("options"))
        XCTAssertNil(command.url)
        XCTAssertEqual(command.timeout, 120)

        let sockPath = "/tmp/zt-wait-\(getpid())-\(UUID().uuidString.prefix(8)).sock"
        unlink(sockPath)
        defer { unlink(sockPath) }
        var addr = try XCTUnwrap(UnixSocket.address(for: sockPath))
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(listener, 0)
        defer { close(listener) }
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        XCTAssertEqual(bound, 0)
        XCTAssertEqual(Darwin.listen(listener, 2), 0)

        let pane = ListResult.Pane(
            token: 41, drawer: nil, title: "Options", cwd: nil, busy: false, agent: nil, name: "options", parent: 31,
            kind: "web", url: "http://127.0.0.1:4555/tok/index.html")
        let expected = WaitResult(reason: .message, value: .object(["choice": .string("left")]), pane: pane)

        let serverDone = expectation(description: "server handled page.wait")
        var capturedRequest: ControlRequest?
        DispatchQueue.global().async {
            let conn = accept(listener, nil, nil)
            if conn >= 0 {
                var line = Data()
                var byte: UInt8 = 0
                while read(conn, &byte, 1) == 1, byte != 0x0A { line.append(byte) }
                capturedRequest = try? ControlRequest.decode(line).get()
                if let request = capturedRequest, let data = try? expected.responseLine(id: request.id) {
                    _ = UnixSocket.writeAll(data, to: conn)
                }
                close(conn)
            }
            serverDone.fulfill()
        }

        let client = ControlClient(path: sockPath, caller: ControlCaller(pane: 31))
        let result = try command.waitForMessage(token: 41, timeout: 120, through: client)
        wait(for: [serverDone], timeout: 2)

        XCTAssertEqual(capturedRequest?.cmd, .pageWait)
        XCTAssertEqual(capturedRequest?.args.pane, .token(41))
        XCTAssertNil(capturedRequest?.args.url)
        XCTAssertEqual(capturedRequest?.args.timeout, 120)
        XCTAssertEqual(capturedRequest?.caller, ControlCaller(pane: 31))
        XCTAssertEqual(result, expected)
        XCTAssertEqual(WaitAnswer.exitCode(for: result), 6)
    }
}
