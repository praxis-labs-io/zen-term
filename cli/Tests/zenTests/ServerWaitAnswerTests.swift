import ControlProtocol
import Foundation
import ServerKit
import XCTest
import ZenTermTestSupport

@testable import zen

final class ServerWaitAnswerTests: XCTestCase {
    private func panes(_ terminals: [ServerTerminal], caller: String? = nil, core: String? = nil) -> ServerPanes {
        ServerPanes(
            terminals: terminals,
            live: ServerLayout(
                terminals: terminals.filter(\.isLive), machines: [], documents: [], caller: caller, core: core))
    }

    private func wait(_ fields: [String: Any]) throws -> ServerWait {
        let base: [String: Any] = ["terminal": "t7", "ended": true, "reason": "status", "children": []]
        let json = try JSONSerialization.data(withJSONObject: base.merging(fields) { $1 })
        return try JSONDecoder().decode(ServerWait.self, from: json)
    }

    private let noText: (String) async throws -> String = { _ in
        XCTFail("read a text it did not need")
        return ""
    }

    func test_aProgramThatExitedNonzero_answersExitedWithItsLastLines_andExits4() async throws {
        let ended = try ServerTerminal.fixture([
            "address": "t7", "state": "finished", "reason": "exited", "exit_code": 3,
            "labels": ["zen.pane": "34", "zen.name": "tests"],
        ])
        let answer = try await ServerWaitAnswer.pane(
            wait(["reason": "exit", "exit_code": 3]), in: panes([ended]), exitText: { _ in "FAIL x\n" })

        XCTAssertEqual(answer.reason, .exited)
        XCTAssertEqual(answer.exitCode, 3)
        XCTAssertEqual(answer.text, "FAIL x\n")
        XCTAssertEqual(answer.pane?.token, 34)
        XCTAssertEqual(answer.pane?.name, "tests")
        XCTAssertEqual(WaitAnswer.exitCode(for: answer), ZenFailure.programFailedCode)
    }

    func test_aProgramAPersonEnded_answersWhoEndedIt_asAPaneAndAsAChild() async throws {
        let parent = try ServerTerminal.fixture(["address": "t1", "labels": ["zen.pane": "1"]])
        let closed = try ServerTerminal.fixture([
            "address": "t7", "state": "finished", "reason": "killed", "parent": "t1", "ended_by_user": "close",
            "labels": ["zen.pane": "34"],
        ])
        let all = panes([parent, closed], caller: "t1")

        let pane = try await ServerWaitAnswer.pane(
            wait(["reason": "exit", "ended_by_user": "close"]), in: all, exitText: { _ in "" })
        let child = try await ServerWaitAnswer.children(
            wait([
                "terminal": "t1", "reason": "children",
                "children": [
                    ["terminal": "t7", "ended": true, "reason": "exit", "ended_by_user": "quit", "children": []]
                ],
            ]), .any, in: all, exitText: { _ in "" })
        let plain = try await ServerWaitAnswer.pane(wait(["reason": "exit"]), in: all, exitText: { _ in "" })

        XCTAssertEqual(pane.endedByUser, "close")
        XCTAssertEqual(child.children?.first?.endedByUser, "quit")
        XCTAssertNil(plain.endedByUser)
    }

    func test_aWaitAnswersWhatBecameOfATaskThatWasNotSentInTime() async throws {
        func answer(_ task: [String: Any]?) async throws -> FirstTask? {
            let terminal = try ServerTerminal.fixture(task.map { ["first_message": $0] } ?? [:])
            return try await ServerWaitAnswer.pane(wait([:]), in: panes([terminal]), exitText: noText).pane?.firstTask
        }
        let ran = FirstTask(
            try XCTUnwrap(
                ServerTerminal.fixture([
                    "first_message": [
                        "sent": false, "kind": "blocked", "reason": "it is blocked", "kept": true, "text": "Trust it?",
                    ]
                ]).firstTask))

        let kept = try await answer(["sent": false, "kind": "blocked", "reason": "it is blocked", "kept": true])
        let sent = try await answer(["sent": true, "kind": "blocked", "turn": 1])
        let dropped = try await answer(["sent": false, "kind": "blocked", "reason": "its program ended first"])
        let inTime = try await answer(nil)

        XCTAssertEqual(ran, FirstTask(sent: false, reason: .blocked, kept: true, text: "Trust it?"))
        XCTAssertEqual(kept, FirstTask(sent: false, reason: .blocked, kept: true))
        XCTAssertEqual(sent, .delivered)
        XCTAssertEqual(dropped, FirstTask(sent: false, reason: .blocked, why: "its program ended first"))
        XCTAssertNil(inTime)
        XCTAssertEqual(ServerPaneVerbs.firstTask(ran, now: kept), ran, "the prompt's text was lost")
        XCTAssertEqual(ServerPaneVerbs.firstTask(ran, now: sent), .delivered)
        XCTAssertEqual(ServerPaneVerbs.firstTask(.delivered, now: inTime), .delivered)
    }

    func test_onlyPiReadsAMessageOnlyBetweenItsCommands() throws {
        for (app, isPi) in [("pi", true), ("claude-code", false), ("codex", false)] {
            let terminal = try ServerTerminal.fixture(["status": ["state": "working", "app": app]])
            XCTAssertEqual(ServerPaneVerbs.readsBetweenCommands(terminal), isPi, app)
        }
        XCTAssertFalse(ServerPaneVerbs.readsBetweenCommands(try ServerTerminal.fixture([:])))
    }

    func test_limitedForceReachesAQuestion_andNeverAPermissionOrALogin() throws {
        for (kind, reaches) in [("question", true), ("permission", false), ("auth", false), (nil, false)] {
            var status = ["state": "blocked", "app": "claude-code"]
            status["kind"] = kind
            let target = try ServerTerminal.fixture(["address": "t9", "status": status])
            XCTAssertEqual(ServerPaneVerbs.mayForce(into: target, limited: true), reaches, kind ?? "no kind")
            XCTAssertTrue(ServerPaneVerbs.mayForce(into: target, limited: false), kind ?? "no kind")
        }
    }

    func test_forceIsLimitedFromAnAgentsPaneAndBelow_notFromAPaneAPersonStarted() throws {
        func pane(_ address: String, runs argv: String..., parent: String? = nil) throws -> ServerTerminal {
            var fields: [String: Any] = [
                "address": address,
                "foreground": [
                    "pid": 52, "name": "2.1.37", "argv": argv.isEmpty ? ["-zsh"] : argv, "cwd": "/repo", "shell": false,
                ],
            ]
            fields["parent"] = parent
            return try .fixture(fields)
        }
        let live = [
            try pane("t1"), try pane("t2", parent: "t1"),
            try pane("t3", runs: "claude"), try pane("t4", parent: "t3"), try pane("t5", parent: "t4"),
            try pane("t6", runs: "pi"), try pane("t7", runs: "agy"),
            try pane("t8", parent: "t90"), try pane("t9", parent: "air/t1"),
            try pane("t11", runs: "node", "/opt/bin/gemini"),
            try .fixture(["address": "t10", "status": ["state": "working", "app": "grok"]]),
        ]
        for address in ["t1", "t2"] {
            XCTAssertFalse(ServerPaneVerbs.forcesOnlyQuestions(from: address, among: live), address)
        }
        for address in ["t3", "t4", "t5", "t6", "t7", "t8", "t9", "t10", "t11", "t91"] {
            XCTAssertTrue(ServerPaneVerbs.forcesOnlyQuestions(from: address, among: live), address)
        }
    }

    func test_eachServerReasonAnswersInZensWord_withItsExitCode() async throws {
        let live = try ServerTerminal.fixture(["labels": ["zen.pane": "34"]])
        let cases: [(String, WaitReason, Int32)] = [
            ("status", .stopped, 0), ("not_started", .stopped, 0), ("output", .output, 0),
            ("timeout", .timeout, ZenFailure.timeoutCode), ("message", .message, ZenFailure.messageCode),
        ]
        for (word, reason, code) in cases {
            let answer = try await ServerWaitAnswer.pane(wait(["reason": word]), in: panes([live]), exitText: noText)
            XCTAssertEqual(answer.reason, reason, word)
            XCTAssertNil(answer.exitCode, word)
            XCTAssertEqual(WaitAnswer.exitCode(for: answer), code, word)
        }
    }

    func test_anyChildAnswersWithTheNewsOfTheChildThatHadIt_andAllWithStopped() async throws {
        let parent = try ServerTerminal.fixture(["address": "t1", "labels": ["zen.pane": "1"]])
        let failed = try ServerTerminal.fixture([
            "address": "t2", "state": "finished", "reason": "exited", "exit_code": 1, "parent": "t1",
            "labels": ["zen.pane": "2"],
        ])
        let running = try ServerTerminal.fixture(["address": "t3", "parent": "t1", "labels": ["zen.pane": "3"]])
        let all = panes([parent, failed, running], caller: "t1")
        let children: [[String: Any]] = [
            ["terminal": "t2", "ended": true, "reason": "exit", "exit_code": 1, "children": []],
            ["terminal": "t3", "ended": false, "reason": "running", "children": []],
        ]

        let any = try await ServerWaitAnswer.children(
            wait(["terminal": "t1", "reason": "children", "children": children]), .any, in: all,
            exitText: { _ in "boom" })
        XCTAssertEqual(any.reason, .exited)
        XCTAssertEqual(any.children?.map(\.pane.token), [2, 3])
        XCTAssertEqual(any.children?.map(\.reason), [.exited, nil])
        XCTAssertEqual(any.children?.first?.text, "boom")
        XCTAssertEqual(WaitAnswer.exitCode(for: any), ZenFailure.programFailedCode)

        let none = try await ServerWaitAnswer.children(
            wait(["terminal": "t1", "reason": "children"]), .all, in: all, exitText: noText)
        XCTAssertEqual(none.reason, .noChildren)
    }

    func test_theShortFormAndExitCodeLeaveOutAPaneAnAgentClosed_unlessItsCloseIsTheNewsThatEndedTheWait() async throws {
        let parent = try ServerTerminal.fixture(["address": "t1", "labels": ["zen.pane": "1"]])
        func child(_ address: String, _ fields: [String: Any]) throws -> ServerTerminal {
            let base: [String: Any] = ["address": address, "state": "finished", "parent": "t1"]
            return try ServerTerminal.fixture(base.merging(fields) { $1 })
        }
        let all = try panes(
            [
                parent, child("t2", ["reason": "exited", "exit_code": 1]), child("t3", ["reason": "killed"]),
                child("t4", ["reason": "killed", "ended_by_user": "close"]),
            ], caller: "t1")
        func ended(_ addresses: [String], _ reason: String = "children") throws -> ServerWait {
            let children = addresses.map { ["terminal": $0, "ended": true, "reason": "exit", "children": []] }
            return try wait(["terminal": "t1", "reason": reason, "children": children])
        }
        func answer(_ wait: ServerWait, _ mode: WaitChildren) async throws -> WaitResult {
            try await ServerWaitAnswer.children(wait, mode, in: all, exitText: { _ in "" })
        }

        let every = try await answer(ended(["t2", "t3", "t4"]), .all)
        let closed = try await answer(ended(["t3"]), .all)
        let news = try await answer(ended(["t3"]), .any)
        let message = try await answer(ended(["t2", "t3"], "message"), .any)

        func shown(_ result: WaitResult) -> [String?]? {
            result.children?.filter { !$0.closedByAgent }.map(\.pane.address)
        }

        XCTAssertEqual(every.children?.map(\.pane.address), ["t2", "t3", "t4"])
        XCTAssertEqual(shown(every), ["t2", "t4"])
        XCTAssertEqual(closed.reason, .stopped)
        XCTAssertEqual(WaitAnswer.exitCode(for: closed), 0)
        XCTAssertEqual(WaitAnswer.exitCode(for: every), ZenFailure.programFailedCode)
        XCTAssertEqual(WaitAnswer.exitCode(for: news), ZenFailure.programFailedCode)
        XCTAssertEqual(try WaitSummary.text(closed), "reason: stopped\nclosed by an agent: 1")
        XCTAssertEqual(shown(news), ["t3"])
        XCTAssertEqual(shown(message), ["t2"])
        XCTAssertFalse(try JSONOutput.text(every).contains("closedByAgent"))
    }

    func test_aMessageCarriesItsSendersAddressAndName() async throws {
        let waited = try ServerTerminal.fixture(["address": "t7", "labels": ["zen.pane": "7"]])
        let sender = try ServerTerminal.fixture(["address": "t9", "labels": ["zen.pane": "9", "zen.name": "review"]])
        let message = try wait(["ended": false, "reason": "message", "from": "t9"])

        let pane = try await ServerWaitAnswer.pane(message, in: panes([waited, sender]), exitText: noText)
        let children = try await ServerWaitAnswer.children(message, .any, in: panes([sender]), exitText: noText)

        XCTAssertEqual([pane.from, pane.fromName], ["t9", "review"])
        XCTAssertEqual([children.from, children.fromName], ["t9", "review"])
    }

    func test_anEndedPaneAnswersToItsTokenOrName_untilALiveOneTakesIt_theCallersFirst() throws {
        let caller = try ServerTerminal.fixture(["address": "t1", "labels": ["zen.pane": "1"]])
        let theirs = try ServerTerminal.fixture([
            "address": "t5", "state": "finished", "parent": "t9",
            "labels": ["zen.pane": "5", "zen.name": "tests", "zen.parent": "t9"],
        ])
        let mine = try ServerTerminal.fixture([
            "address": "t4", "state": "finished", "parent": "t1",
            "labels": ["zen.pane": "4", "zen.name": "tests", "zen.parent": "t1"],
        ])
        let ended = panes([caller, mine, theirs], caller: "t1")

        XCTAssertEqual(try ended.pane(.name("tests")).address, "t4")
        XCTAssertEqual(try ended.pane(.token(5)).address, "t5")
        XCTAssertThrowsError(try ended.pane(.token(6)))
        XCTAssertEqual(try ended.pane(.name("tests"), onlyCallers: true).address, "t4")
        let othersEnded = panes([caller, theirs], caller: "t1")
        XCTAssertEqual(try othersEnded.pane(.name("tests")).address, "t5")
        XCTAssertThrowsError(try othersEnded.pane(.name("tests"), onlyCallers: true))
        XCTAssertEqual(try othersEnded.pane(.name("t5"), onlyCallers: true).address, "t5")

        let relaunched = try ServerTerminal.fixture([
            "address": "t8", "parent": "t1", "labels": ["zen.pane": "8", "zen.name": "tests", "zen.parent": "t1"],
        ])
        XCTAssertEqual(try panes([caller, mine, relaunched], caller: "t1").pane(.name("tests")).address, "t8")
    }

    func test_aPaneTheAppShowsKeepsTheAppsFacts_andTakesItsProcessNameAndParentFromTheServer() throws {
        let parent = try ServerTerminal.fixture(["address": "t1", "labels": ["zen.pane": "1"]])
        let child = try ServerTerminal.fixture([
            "address": "t2", "parent": "t1", "title": "server title",
            "labels": ["zen.pane": "2", "zen.name": "review", "zen.parent": "t1"],
            "foreground": ["pid": 52, "name": "claude", "argv": ["claude"], "cwd": "/repo", "shell": false],
        ])
        let app = ListResult.Pane(
            token: 2, address: "t2", drawer: .bottom, title: "app title", cwd: "/app", busy: true,
            agent: ListResult.Agent(name: "claude", state: .working), firstTask: .delivered, tabNamed: true)
        let tab = ViewResult.Tab(key: UUID(), id: "w1.t1", title: "", active: true, panes: [app])
        let workspace = ViewResult.Workspace(
            key: UUID(), title: "app", folder: "/app", machine: nil, configured: false, worktree: nil, active: true,
            tabs: [tab])
        var both = panes([parent, child])
        both.shown = ViewResult(windows: [ViewResult.Window(id: "w1", key: true, workspaces: [workspace])])

        let listed = both.listing(child)

        XCTAssertEqual(
            listed,
            app.overlaying(
                token: app.token, process: ListResult.Process(pid: 52, program: "claude"), name: "review", parent: 1,
                parentAddress: "t1"))
        XCTAssertEqual(panes([parent, child]).listing(child).title, "server title", "no view, no overlay")
    }

    func test_anotherMachinesEndedPaneOfANameIsItsNewest_byTheOrderItsServerStartedThem() throws {
        let newer = try ServerTerminal.fixture([
            "address": "air/t9", "state": "finished", "labels": ["zen.pane": "3", "zen.name": "tests"],
        ])
        let older = try ServerTerminal.fixture([
            "address": "air/t3", "state": "finished", "labels": ["zen.pane": "8", "zen.name": "tests"],
        ])

        XCTAssertEqual(try panes([newer, older]).pane(.name("tests")).address, "air/t9")
        XCTAssertEqual(try panes([older, newer]).pane(.name("tests")).address, "air/t9")
    }

    func test_aPanesParentIsTheTerminalItsLabelNames_whenTheServerRecordedNone() throws {
        let parent = try ServerTerminal.fixture(["address": "t1", "labels": ["zen.pane": "901"]])
        let child = try ServerTerminal.fixture(["address": "t2", "labels": ["zen.pane": "902", "zen.parent": "t1"]])

        let listed = panes([parent, child]).listing(child)

        XCTAssertEqual(listed.parent, 901)
        XCTAssertEqual(listed.parentAddress, "t1")
    }

    func test_twoLivePanesOfANameStayAmbiguous_evenWithAnEndedOne() throws {
        let terminals = try [
            ServerTerminal.fixture(["address": "t1", "labels": ["zen.pane": "1", "zen.name": "tests"]]),
            ServerTerminal.fixture(["address": "t2", "labels": ["zen.pane": "2", "zen.name": "tests"]]),
            ServerTerminal.fixture([
                "address": "t3", "state": "finished", "labels": ["zen.pane": "3", "zen.name": "tests"],
            ]),
        ]

        XCTAssertThrowsError(try panes(terminals).pane(.name("tests"))) {
            XCTAssertTrue(($0 as? ZenFailure)?.message.contains("ambiguous") == true, "\($0)")
        }
    }

    func test_outsideAPaneAVerbWithNoPaneSaysToNameOne() throws {
        let only = try ServerTerminal.fixture(["labels": ["zen.pane": "1"]])

        XCTAssertThrowsError(try panes([only]).pane(nil)) {
            XCTAssertEqual(
                ($0 as? ZenFailure)?.message, "Name a pane: outside a pane, zen has no pane of its own. (bad_request)")
        }
    }

    func test_aNumberNamesOnlyThePaneThisMacsAppStarted_whenAnotherMacsAppStartedOneWithTheSameNumber() throws {
        let ours = try ServerTerminal.fixture([
            "address": "t44n", "labels": ["zen.pane": "3125", "zen.started-by": "here"],
        ])
        let theirs = try ServerTerminal.fixture([
            "address": "t44w", "labels": ["zen.pane": "3125", "zen.started-by": "work-mac"],
        ])
        let both = panes([theirs, ours], core: "here")

        XCTAssertEqual(try both.pane(.token(3125)).address, "t44n")
        XCTAssertEqual(both.listing(ours).token, 3125)
        XCTAssertNil(both.listing(theirs).token)
    }

    func test_twoLivePanesOfANumberStayAmbiguous_evenWithAnEndedOne() throws {
        let terminals = try [
            ServerTerminal.fixture(["address": "t1", "labels": ["zen.pane": "7"]]),
            ServerTerminal.fixture(["address": "t2", "labels": ["zen.pane": "7"]]),
            ServerTerminal.fixture(["address": "t3", "state": "finished", "labels": ["zen.pane": "7"]]),
        ]

        XCTAssertThrowsError(try panes(terminals).pane(.token(7))) {
            XCTAssertEqual(
                ($0 as? ZenFailure)?.message, "2 panes are pane 7: t1, t2. Name one by its address. (ambiguous)")
        }
    }

    func test_theAppsViewOfAPaneAnotherMacStarted_listsNoNumber() throws {
        let theirs = try ServerTerminal.fixture([
            "address": "t44w", "labels": ["zen.pane": "3125", "zen.started-by": "work-mac"],
        ])
        let app = ListResult.Pane(
            token: 3125, address: "t44w", drawer: nil, title: "", cwd: "/", busy: false, agent: nil)

        XCTAssertNil(ServerListing.pane(app, serving: theirs, in: panes([theirs]).live).token)
    }

    func test_twoPanesThisMacStartedWithOneNumber_areAmbiguous_andNameTheirAddresses() throws {
        let first = try ServerTerminal.fixture([
            "address": "t1", "labels": ["zen.pane": "7", "zen.started-by": "here"],
        ])
        let second = try ServerTerminal.fixture(["address": "t2", "labels": ["zen.pane": "7"]])

        XCTAssertThrowsError(try panes([first, second], core: "here").pane(.token(7))) {
            XCTAssertEqual(
                ($0 as? ZenFailure)?.message, "2 panes are pane 7: t1, t2. Name one by its address. (ambiguous)")
        }
    }

    func test_lastLinesDropsTrailingBlankLinesBeforeCounting() {
        XCTAssertEqual(ServerWaitAnswer.lastLines("a\nb\nc\n\n  \n", count: 2), "b\nc")
    }

    func test_lastLinesOfAFullScreenProgramCountsOnlyLinesWithText_andKeepsTheBlankOnesBetween() {
        let screen = "banner\nanswer\n\n\nend\n" + String(repeating: "  \n", count: 9) + "> \nstatus\n"
        let padding = String(repeating: "  \n", count: 9)

        XCTAssertEqual(
            ServerWaitAnswer.lastLines(screen, count: 4, countingBlank: false),
            "answer\n\n\nend\n" + padding + "> \nstatus")
        XCTAssertEqual(
            ServerWaitAnswer.lastLines(screen, count: 40, countingBlank: false),
            "banner\nanswer\n\n\nend\n" + padding + "> \nstatus")
        XCTAssertEqual(ServerWaitAnswer.lastLines("\n \n", count: 4, countingBlank: false), "")
        XCTAssertEqual(ServerWaitAnswer.lastLines(screen, count: 4), "  \n  \n> \nstatus")
    }

    func test_linesOfAFullScreenProgramAskFurtherBackUntilEnoughRowsHoldText() async throws {
        let history = (1...10).flatMap { ["row \($0)", "", ""] }
        var asked: [Int] = []
        let read: (Int) -> (text: String, fullScreen: Bool) = { lines in
            asked.append(lines)
            return (history.suffix(lines).joined(separator: "\n"), true)
        }

        let some = try await ServerPaneVerbs.lastLines(3) { read($0) }
        XCTAssertEqual(some, "row 8\n\n\nrow 9\n\n\nrow 10")
        XCTAssertEqual(asked, [3, 6, 12])

        asked = []
        let all = try await ServerPaneVerbs.lastLines(20) { read($0) }
        XCTAssertTrue(all.hasPrefix("row 1\n") && all.hasSuffix("row 10"), all)
        XCTAssertEqual(asked, [20, 40, 80], "it stops once a read brings nothing more")
    }

    func test_linesOfAPlainProgramAreReadOnce() async throws {
        var asked: [Int] = []
        let text = try await ServerPaneVerbs.lastLines(3) {
            asked.append($0)
            return ("a\n\n\nb\n", false)
        }
        XCTAssertEqual(text, "\n\nb")
        XCTAssertEqual(asked, [3])
    }
}
