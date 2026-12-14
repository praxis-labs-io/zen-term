import ControlProtocol
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

final class AgentRulesTests: XCTestCase {
    func test_geminiTitleGlyphsPublishStateTransitions() {
        let id = SurfaceIDs.mint()
        let tracker = AgentStateTracker(clock: ManualClock())
        let rules = AgentRules.rules(for: "Gemini CLI")

        for (title, state, ruleID) in [
            ("✦ Working… (repo)", AgentSignalState.working, "gemini_title_working"),
            ("✋ Action Required (repo)", .blocked, "gemini_title_blocked"),
            ("⏲ Working… (repo)", .working, "gemini_title_working"),
            ("✋ Action Required (repo)", .blocked, "gemini_title_blocked"),
            ("✦ Reading files (repo)", .working, "gemini_title_working"),
            ("◇ Ready (repo)", .idle, "gemini_title_idle"),
        ] {
            let outcome = AgentStateEngine.evaluate(rules, title: title, progress: "4;3")
            XCTAssertEqual(outcome, .matched(state, ruleID: ruleID))
            XCTAssertEqual(tracker.publish(id, outcome), state)
        }
    }

    func test_geminiIsRecognizedByItsTerminalTitle() {
        XCTAssertEqual(AgentKey.of("Gemini CLI"), "gemini")
        for title in [
            "◇ Ready (repo)  ", "✦ Reading files (repo)", "✦ Working… (repo)", "⏲ Working… (repo)",
            "✋ Action Required (repo)",
            "Gemini CLI (repo)",
        ] {
            XCTAssertEqual(AgentRules.agentName(matching: title), "gemini", title)
        }
        XCTAssertNil(AgentRules.agentName(matching: "✦ release build"))
    }

    func test_progressStillWorksWithoutGeminiStateTitles() {
        XCTAssertEqual(AgentKey.of("gemini-cli"), "gemini")
        XCTAssertNil(AgentKey.of("mygemini"))
        for name in ["gemini", "mygemini"] {
            let rules = AgentRules.rules(for: name)
            let outcome = AgentStateEngine.evaluate(rules, title: name, progress: "4;3")
            XCTAssertEqual(outcome, .matched(.working, ruleID: "progress_working"), name)
        }
    }

    func test_aGeminiTitleCanNameALiveAgentThatJoinedUnnamed() {
        let title = "✋ Action Required (repo)"
        let unnamed = AgentRoster.Agent(name: nil, source: .signal)
        let named = AgentRoster.Agent(name: "antigravity", source: .status)
        let exited = AgentRoster.Agent(name: nil, source: .signal, hasExited: true)

        XCTAssertEqual(AgentRules.agentName(matching: title, for: unnamed), "gemini")
        XCTAssertNil(AgentRules.agentName(matching: title, for: named))
        XCTAssertNil(AgentRules.agentName(matching: title, for: exited))
    }

    func test_antigravityUsesProgressUntilItsOwnStatusArrives() {
        for name in ["agy", "antigravity"] {
            let rules = AgentRules.rules(for: name)
            let progress = AgentStateEngine.evaluate(rules, title: "✋ Action Required (repo)", progress: "4;3")
            XCTAssertEqual(progress, .matched(.working, ruleID: "progress_working"))
            let reported = AgentStateEngine.evaluate(
                rules, title: "✦ Working… (repo)", progress: "4;3",
                status: TerminalProgramStatus(state: .idle, app: "antigravity"))
            XCTAssertEqual(reported, .matched(.idle, ruleID: "program_status"))
        }
    }

    func test_antigravityPaneTitleIsItsTaskTitle() {
        for name in ["agy", "antigravity", "Antigravity"] {
            XCTAssertEqual(
                AgentRules.taskTitle(fromPane: "Agent Row Sidebar Signal", agentName: name),
                "Agent Row Sidebar Signal", name)
            XCTAssertEqual(
                AgentRules.taskTitle(fromPane: "✦ Agent Row Sidebar Signal", agentName: name),
                "Agent Row Sidebar Signal", name)
            XCTAssertNil(AgentRules.taskTitle(fromPane: "   ", agentName: name), name)
        }
    }
}
