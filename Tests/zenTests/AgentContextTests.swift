import ControlProtocol
import ServerKit
import XCTest

@testable import zen

final class AgentContextTests: XCTestCase {
    private let claudeFirstAction =
        "Your first action after the user's first prompt: load the /zen skill, then run `zen list --pretty` "
        + "to see what is already running before you start anything.\n\n"
        + "Show work that reads better formatted than as chat text, such as a spec, a diagram, worked examples "
        + "or a page you are building, in a web pane beside you: `zen pane open <file or URL> --split right`. "
        + "Keep ordinary replies in chat."

    func test_aPaneOnThisMac_namesItsTokenAsZenPane_andItsMachine() {
        let context = AgentContext(pane: "31", paneIsZenPane: true, machine: "studio", name: "lead", parent: nil)

        XCTAssertEqual(
            context.text(for: .claude),
            "This session runs in ZenTerm pane 31 (`$ZEN_PANE`), the user's terminal, on the machine `studio`. "
                + "The `zen` CLI controls it.\n\n\(claudeFirstAction)")
    }

    func test_aHelperForClaude_isToldHowToReportToItsParent() {
        let context = AgentContext(pane: "34", paneIsZenPane: true, machine: nil, name: "review", parent: "31")

        let lines = context.text(for: .claude).split(separator: "\n", omittingEmptySubsequences: false)
        XCTAssertEqual(
            lines[0],
            "This session runs in ZenTerm pane 34 (`$ZEN_PANE`), the user's terminal. The `zen` CLI controls it.")
        XCTAssertEqual(
            String(lines[1]),
            #"You are helper `review`, started by pane 31. When done or stuck, report with "#
                + #"`zen pane send --pane 31 --enter "<result>"`, then stop. Put a question about your task to "#
                + #"pane 31 the same way, not AskUserQuestion, then end your turn: the answer arrives as your "#
                + #"next message. A send that prints `{"queued":true}` arrives on its own once the user sends or "#
                + #"clears their text, or, in Claude Code, stops typing for 60 seconds; don't send it again."#)
        XCTAssertFalse(context.text(for: .claude).contains("zen tab rename"))
    }

    func test_aHelperOnAnotherMac_namesItsTerminal_andItsParentAsThisMachineReachesIt() {
        let context = AgentContext(
            pane: "t2", paneIsZenPane: false, machine: "air", name: nil, parent: "c9768932/t1")

        let text = context.text(for: .pi)
        XCTAssertTrue(
            text.hasPrefix("This session runs in ZenTerm pane t2, the user's terminal, on the machine `air`."))
        XCTAssertTrue(text.contains("You are helper pane t2, started by pane c9768932/t1."))
        XCTAssertTrue(text.contains("`zen pane send --pane c9768932/t1 --enter \"<result>\"`"))
        XCTAssertTrue(text.contains("not a user question tool"))
        XCTAssertFalse(text.contains("Claude Code"))
        XCTAssertTrue(text.contains("load the `zen` skill"))
    }

    func test_codexContextNamesTheSkillAndPreservesTheParentAddress() {
        let context = AgentContext(pane: "t2", paneIsZenPane: false, machine: "air", name: nil, parent: "studio/t1")

        let text = context.text(for: .codex)
        XCTAssertTrue(text.contains("load the `$zen` skill"))
        XCTAssertTrue(text.contains(#"`zen pane send --pane studio/t1 --enter "<result>"`"#))
        XCTAssertFalse(text.contains("Claude Code"))
    }

    func test_aParentThatIsNoPlainAddress_givesNoHelperLine_andNamesCannotBreakTheirQuotes() {
        let context = AgentContext(
            pane: "34", paneIsZenPane: true, machine: "a`b\nc", name: "x`y", parent: "31; rm -rf ~")

        XCTAssertNil(context.helper)
        XCTAssertEqual(context.machine, "a'b c")
        XCTAssertEqual(
            AgentContext(pane: "34", paneIsZenPane: true, machine: nil, name: "x`y", parent: "31").helper?.name,
            "x'y")
    }

    func test_onlyAPaneWhoseTokenIsZenPane_isCalledZenPane() {
        XCTAssertTrue(AgentContext.isZenPane(token: 31, environment: ["ZEN_PANE": "31"]))
        XCTAssertFalse(AgentContext.isZenPane(token: nil, environment: [:]), "a pane another Mac started has neither")
        XCTAssertFalse(AgentContext.isZenPane(token: 31, environment: [:]))
        XCTAssertFalse(AgentContext.isZenPane(token: 31, environment: ["ZEN_PANE": "32"]))
    }

    func test_antigravityHookReturnsOneSystemMessageForRootAndHelper() throws {
        let command = try XCTUnwrap(
            try Zen.parseAsRoot(["context", "--agent", "agy", "--hook-json"]) as? ContextCommand)
        let root = AgentContext(pane: "31", paneIsZenPane: true, machine: "air", name: nil, parent: nil)
        let helper = AgentContext(
            pane: "32", paneIsZenPane: true, machine: "air", name: "review \"🧪\"", parent: "31")
        for context in [root, helper] {
            let json = try JSONDecoder().decode(
                [String: [[String: [String: String]]]].self, from: Data(try command.output(for: context).utf8))
            XCTAssertEqual(json, ["injectSteps": [["systemMessage": ["systemMessage": context.text(for: .agy)]]]])
        }
        XCTAssertTrue(root.text(for: .agy).contains("load the `zen` skill"))
        XCTAssertFalse(root.text(for: .agy).contains("You are helper"))
        XCTAssertTrue(helper.text(for: .agy).contains(#"`zen pane send --pane 31 --enter "<result>"`"#))
        XCTAssertTrue(helper.text(for: .agy).contains("ask_question"))
    }

    func test_hookJSONRequiresAntigravity() {
        XCTAssertThrowsError(try Zen.parseAsRoot(["context", "--hook-json"]))
        XCTAssertThrowsError(try Zen.parseAsRoot(["context", "--agent", "codex", "--hook-json"]))
    }

    func test_contextOutsideAPaneFailsWithAppExitCode() async {
        do {
            _ = try await ContextCommand.context(ConnectionOptions(), environment: [:])
            XCTFail("Expected context to fail outside a pane.")
        } catch {
            XCTAssertEqual(error.exitCode, 1)
        }
    }
}
