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

        let pane = ListResult.Pane(
            token: 41, drawer: nil, title: "Options", cwd: nil, busy: false, agent: nil, name: "options", parent: 31,
            kind: "web", url: "http://127.0.0.1:4555/tok/index.html")
        let expected = WaitResult(reason: .message, value: .object(["choice": .string("left")]), pane: pane)

        var capturedClient: ControlClient?
        var capturedArgs: ControlArgs?
        let client = ControlClient(path: "/app.sock", caller: ControlCaller(pane: 31))
        let result = try command.waitForMessage(token: 41, timeout: 120, through: client) { sentClient, args in
            capturedClient = sentClient
            capturedArgs = args
            return expected
        }

        XCTAssertEqual(capturedClient?.replyTimeout, time_t(120 + 2 * ControlWire.answerMargin))
        XCTAssertEqual(capturedClient?.caller, ControlCaller(pane: 31))
        XCTAssertEqual(capturedArgs?.pane, .token(41))
        XCTAssertNil(capturedArgs?.url)
        XCTAssertEqual(capturedArgs?.timeout, 120)
        XCTAssertEqual(result, expected)
        XCTAssertEqual(WaitAnswer.exitCode(for: result), 6)
    }

    func test_resolvePaneWaitPrefersLocalAppShowingCallerOrNamedSocket_andChecksLocalWebPaneBeforeTerminalWait()
        async throws
    {
        let page = ListResult.Pane(
            token: 41, drawer: nil, title: "Options", cwd: nil, busy: false, agent: nil, name: "options", parent: 31,
            kind: WebPane.kind, url: "http://127.0.0.1:4555/tok/index.html")
        let tab = ViewResult.Tab(key: UUID(), id: "w1.t1", title: "", active: true, panes: [page])
        let workspace = ViewResult.Workspace(
            key: UUID(), title: "app", folder: "/src/app", machine: nil, configured: false, worktree: nil,
            active: true, tabs: [tab])
        let view = ViewResult(windows: [ViewResult.Window(id: "w1", key: true, workspaces: [workspace])])

        let shownVerbs = ServerPaneVerbs(
            server: MachineServer.resolve(environment: [:]),
            app: ControlClient(path: "/app.sock", caller: ControlCaller(pane: 31)),
            shown: view)
        let localAnswer = WaitResult(reason: .message, value: .bool(true), pane: page)
        let pickedLocal = try await WaitCommand.resolvePaneWait(
            pane: .name("options"), socketNamed: false, verbs: shownVerbs,
            relay: {
                XCTFail("relay should not be checked when the local app shows this pane")
                return (false, nil)
            },
            waitPage: { _, token in
                XCTAssertEqual(token, 41)
                return localAnswer
            },
            waitTerminal: {
                XCTFail("terminal wait should not run for a web pane")
                return WaitResult(reason: .timeout, pane: page)
            })
        XCTAssertEqual(pickedLocal, localAnswer)

        let unshownVerbs = ServerPaneVerbs(
            server: MachineServer.resolve(environment: [:]),
            app: ControlClient(path: "/app.sock", caller: nil),
            shown: view)
        let relayedAnswer = WaitResult(reason: .message, value: .string("from-relay"), pane: page)
        let pickedRelay = try await WaitCommand.resolvePaneWait(
            pane: .name("options"), socketNamed: false, verbs: unshownVerbs,
            relay: { (true, relayedAnswer) },
            waitPage: { _, _ in
                XCTFail("local app should yield to relay when caller is not shown")
                return localAnswer
            },
            waitTerminal: { WaitResult(reason: .timeout, pane: page) })
        XCTAssertEqual(pickedRelay, relayedAnswer)

        let pickedLocalAfterRelayMiss = try await WaitCommand.resolvePaneWait(
            pane: .name("options"), socketNamed: false, verbs: unshownVerbs,
            relay: { (true, nil) },
            waitPage: { _, token in
                XCTAssertEqual(token, 41)
                return localAnswer
            },
            waitTerminal: {
                XCTFail("local web pane should be checked before terminal wait")
                return WaitResult(reason: .timeout, pane: page)
            })
        XCTAssertEqual(pickedLocalAfterRelayMiss, localAnswer)
    }

    func test_waitRelayedSlicesLongTimeoutsAndStopsEarlyOnMessageOrClose() async throws {
        let page = ListResult.Pane(
            token: 41, drawer: nil, title: "Options", cwd: nil, busy: false, agent: nil, name: "options", parent: 31,
            kind: WebPane.kind, url: "http://127.0.0.1:4555/tok/index.html")

        var slices: [Int] = []
        let timedOut = try await WaitCommand.waitRelayed(timeout: 100, sliceLimit: 30) { slice in
            slices.append(slice)
            return WaitResult(reason: .timeout, pane: page)
        }
        XCTAssertEqual(slices, [30, 30, 30, 10])
        XCTAssertEqual(timedOut, WaitResult(reason: .timeout, pane: page))

        slices = []
        let delivered = WaitResult(reason: .message, value: .string("ok"), pane: page)
        let answered = try await WaitCommand.waitRelayed(timeout: 100, sliceLimit: 30) { slice in
            slices.append(slice)
            return slices.count == 2 ? delivered : WaitResult(reason: .timeout, pane: page)
        }
        XCTAssertEqual(slices, [30, 30])
        XCTAssertEqual(answered, delivered)

        slices = []
        let missed = try await WaitCommand.waitRelayed(timeout: 100, sliceLimit: 30) { slice in
            slices.append(slice)
            return nil
        }
        XCTAssertEqual(slices, [30])
        XCTAssertNil(missed)
    }
}
