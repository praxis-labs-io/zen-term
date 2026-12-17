import ControlProtocol
import Foundation
import Testing
import ZenTermTestSupport

@testable import zen

@Suite(.leakChecked)
struct WaitSummaryTests {
    private static func pane(
        _ address: String? = "t7", token: Int? = 34, name: String? = "tests", agent: ListResult.Agent? = nil,
        firstTask: FirstTask? = nil
    ) -> ListResult.Pane {
        ListResult.Pane(
            token: token, address: address, drawer: nil, title: "", cwd: nil, busy: false, agent: agent, name: name,
            firstTask: firstTask)
    }

    private static let output = (1...40).map { "line \($0)" }.joined(separator: "\n")

    @Test func aFinishedProgramPrintsItsExitCodeItsFileAndItsLastLines() throws {
        let result = WaitResult(
            reason: .exited, exitCode: 3, text: Self.output, outputFile: "/out/1-34.txt", pane: Self.pane())

        #expect(
            try WaitSummary.text(result) == """
                reason: exited
                pane: t7 tests
                program exit code: 3
                output file: /out/1-34.txt
                last lines:
                  line 37
                  line 38
                  line 39
                  line 40
                """)
    }

    @Test func aFinishedWaitStaysUnderTenLinesWithEveryFactItCanCarry() throws {
        let result = WaitResult(
            reason: .exited, text: Self.output, outputFile: "/out/1-34.txt", endedByUser: "close",
            pane: Self.pane(firstTask: .held(.blocked)))

        let lines = try WaitSummary.text(result).split(separator: "\n")

        #expect(lines.count == 9)
        #expect(lines.contains("program exit code: unknown"))
        #expect(lines.contains("ended by user: close"))
        #expect(lines.contains("first task: not sent, blocked"))
        #expect(lines.last == "  line 40")
    }

    @Test func cutOutputWithNoFileSaysHowToReadTheRest_andWholeOutputDoesNot() throws {
        let cut = try WaitSummary.text(
            WaitResult(reason: .exited, exitCode: 0, text: Self.output, pane: Self.pane()))
        let whole = try WaitSummary.text(WaitResult(reason: .exited, exitCode: 0, text: "ok", pane: Self.pane()))

        #expect(cut.contains("\nmore output: zen pane read t7 --lines 40\n"))
        #expect(whole == "reason: exited\npane: t7 tests\nprogram exit code: 0\nlast lines:\n  ok")
    }

    @Test func aMessageNamesWhoSentIt() throws {
        let agent = WaitResult(reason: .message, from: "air/t9", fromName: "review", pane: Self.pane())
        let person = WaitResult(reason: .message, pane: Self.pane())
        let page = WaitResult(
            reason: .message, value: .bool(true), pane: Self.pane(nil, token: 41, name: "options"))
        let news = WaitResult(reason: .exited, from: "t9", children: [])

        #expect(try WaitSummary.text(agent).contains("\nfrom: air/t9 review, message arrives as your input\n"))
        #expect(try WaitSummary.text(person).contains("\nfrom: the user, message arrives as your input\n"))
        #expect(try WaitSummary.text(page).contains("\nfrom: 41 options\n"))
        #expect(try WaitSummary.text(news).contains("\nfrom: t9, message arrives as your input"))
    }

    @Test func aMessageSaysItArrivesAsInput_apartFromTheSendersStatusText() throws {
        let agent = ListResult.Agent(name: "claude", state: .waiting, status: .done, msg: "Waiting for your input")
        let review = Self.pane("t9", name: "review", agent: agent)
        let one = WaitResult(reason: .message, from: "t9", fromName: "review", pane: review)
        let any = WaitResult(
            reason: .message, from: "t9", fromName: "review", children: [WaitResult.Child(pane: review)])
        let page = WaitResult(reason: .message, value: .bool(true), pane: Self.pane(nil, token: 41, name: "options"))

        #expect(
            try WaitSummary.text(one) == """
                reason: message
                from: t9 review, message arrives as your input
                pane: t9 review
                status: done
                status text: Waiting for your input
                """)
        #expect(
            try WaitSummary.text(any) == """
                reason: message
                from: t9 review, message arrives as your input
                children:
                  t9 review: done, status text: Waiting for your input
                """)
        #expect(try WaitSummary.text(page) == "reason: message\nfrom: 41 options\nvalue: true\npane: 41 options")
    }

    @Test func aPagesValueReadsBackExactlyFromItsLine() throws {
        let value = JSONValue.object([
            "note": .string("two\nlines\nvalue: \"fake\" /a\u{2028}b\u{2029}c\u{85}d"),
            "picks": .array([.number(1), .null]), "ok": .bool(true),
        ])
        let text = try WaitSummary.text(WaitResult(reason: .message, value: value, pane: Self.pane(nil)))

        let lines = text.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("value: ") }

        #expect(text.split(whereSeparator: \.isNewline).count == 4)
        let json = try #require(lines.first).dropFirst("value: ".count)
        #expect(try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)) == value)
    }

    @Test func aStoppedAgentPrintsWhatItWaitsOnAndItsQuestionOnOneLine() throws {
        let agent = ListResult.Agent(
            name: "claude", state: .waiting, status: .blocked, kind: .question, msg: "Which port?\nreason: exited")
        let text = try WaitSummary.text(WaitResult(reason: .stopped, pane: Self.pane(agent: agent)))

        #expect(
            text == """
                reason: stopped
                pane: t7 tests
                status: blocked on question
                status text: Which port? reason: exited
                """)
    }

    @Test func childrenPrintOneLineEach() throws {
        let working = ListResult.Agent(name: "claude", state: .working, status: .working)
        let done = ListResult.Agent(name: "claude", state: .waiting, status: .done)
        let result = WaitResult(
            reason: .exited,
            children: [
                WaitResult.Child(reason: .exited, exitCode: 1, text: "boom", pane: Self.pane()),
                WaitResult.Child(reason: .stopped, pane: Self.pane("t8", name: "review", agent: done)),
                WaitResult.Child(pane: Self.pane("t9", name: nil, agent: working)),
                WaitResult.Child(pane: Self.pane("t10", name: "dev")),
                WaitResult.Child(reason: .exited, pane: Self.pane("t11", name: "old"), closedByAgent: true),
            ])

        #expect(
            try WaitSummary.text(result) == """
                reason: exited
                children:
                  t7 tests: exited, program exit code 1
                  t8 review: stopped, done
                  t9: working
                  t10 dev: running
                closed by an agent: 1
                more output: zen pane read <pane> --lines 40
                """)
    }

    @Test func aKeptFirstTaskSaysNotToSendItAgain_withThePromptThatHoldsIt() throws {
        let kept = FirstTask(sent: false, reason: .blocked, kept: true, text: "Trust this folder?\n\n 1. Yes\n 2. No")
        let line = "first task: kept, blocked, sent once the agent is ready: don't send it again"

        #expect(
            WaitSummary.text(PaneRunResult(pane: 34, address: "t7", firstTask: kept)) == """
                pane: t7
                \(line)
                screen:
                  Trust this folder?
                   1. Yes
                   2. No
                """)
        #expect(
            try WaitSummary.text(
                WaitResult(reason: .timeout, children: [WaitResult.Child(pane: Self.pane(firstTask: kept))]))
                == "reason: timeout\nchildren:\n  t7 tests: running, \(line)")
    }

    @Test func aFirstTaskTheServerGaveUpSaysWhy() throws {
        let dropped = FirstTask(sent: false, reason: .blocked, why: "it worked on something else first")

        #expect(
            try WaitSummary.text(WaitResult(reason: .stopped, pane: Self.pane(firstTask: dropped)))
                == "reason: stopped\npane: t7 tests\nfirst task: not sent, it worked on something else first")
    }

    @Test func aTimeoutPrintsTheCapItHeld() throws {
        let result = WaitResult(reason: .timeout, pane: Self.pane()).capped(at: 600)

        #expect(try WaitSummary.text(result) == "reason: timeout\npane: t7 tests\ntimeout capped: 600 seconds")
    }

    @Test func everyWaitPrintsJSONUnlessAskedForPretty() throws {
        #expect(try (Zen.parseAsRoot(["wait", "34", "--pretty"]) as? WaitCommand)?.pretty == true)
        #expect(try (Zen.parseAsRoot(["wait", "34"]) as? WaitCommand)?.pretty == false)
        let run = ["pane", "run", "--wait", "--pretty", "--", "swift", "test", "--pretty"]
        #expect(try (Zen.parseAsRoot(run) as? PaneCommands.Run)?.pretty == true)
        let plain = try Zen.parseAsRoot(["pane", "run", "--wait", "--", "jq", "--pretty"]) as? PaneCommands.Run
        #expect(plain?.pretty == false)
        #expect(
            try (Zen.parseAsRoot(["pane", "send", "34", "hi", "--wait", "--pretty"]) as? PaneCommands.Send)?.pretty
                == true)
    }
}
