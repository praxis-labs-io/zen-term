import XCTest

@testable import ZenTerm

final class AgentRosterTests: XCTestCase {
    private let id = SurfaceIDs.mint()

    func test_aSignalThatNamesNoAgent_addsNone_asABuildReportingProgress() {
        let roster = AgentRoster()
        var changes = 0
        roster.onLiveChanged = { changes += 1 }

        XCTAssertFalse(roster.identify(id, name: nil, source: .signal))

        XCTAssertFalse(roster.contains(id), "a build tool got a row in the Agents list")
        XCTAssertNil(roster.live(id), "the build's notification would read as an agent waiting")
        XCTAssertEqual(changes, 0)
    }

    func test_aStatusReportThatNamesNoProgram_stillAddsItsAgent() {
        let roster = AgentRoster()

        XCTAssertFalse(roster.identify(id, name: nil, source: .status))

        XCTAssertEqual(roster.live(id), AgentRoster.Agent(name: nil, source: .status))
    }

    func test_aRealName_replacesAMissingOne_evenFromALowerRank() {
        let roster = AgentRoster()
        XCTAssertFalse(roster.identify(id, name: nil, source: .status))

        XCTAssertTrue(roster.identify(id, name: "Claude Code", source: .signal))

        XCTAssertEqual(roster.agents[id]?.name, "Claude Code")
    }

    func test_aMissingName_neverReplacesARealOne() {
        let roster = AgentRoster()
        roster.identify(id, name: "claude", source: .signal)

        roster.identify(id, name: nil, source: .launch)

        XCTAssertEqual(roster.agents[id]?.name, "claude")
    }

    func test_aRealName_isKept_againstAnotherAtTheSameRank() {
        let roster = AgentRoster()
        XCTAssertTrue(roster.identify(id, name: "Claude Code", source: .signal))

        XCTAssertFalse(roster.identify(id, name: "Codex", source: .signal))
        XCTAssertFalse(roster.identify(id, name: "Claude Code", source: .status))

        XCTAssertEqual(roster.agents[id]?.name, "Claude Code")
    }

    func test_aRealName_isKept_againstALowerRank() {
        let roster = AgentRoster()
        roster.identify(id, name: "claude", source: .launch)

        roster.identify(id, name: "Claude Code", source: .signal)

        XCTAssertEqual(roster.agents[id]?.name, "claude")
    }

    func test_aHigherRank_renamesARealName() {
        let roster = AgentRoster()
        roster.identify(id, name: "Claude Code", source: .signal)

        roster.identify(id, name: "claude", source: .launch)

        XCTAssertEqual(roster.agents[id]?.name, "claude")
    }

    func test_aNotificationTitle_namesAKnownAgentOrAListedOne() {
        XCTAssertEqual(AgentRoster.agentName(notifying: "Claude Code", listed: []), "claude")
        XCTAssertEqual(AgentRoster.agentName(notifying: "codex", listed: []), "codex")
        XCTAssertEqual(AgentRoster.agentName(notifying: "π - app | pi", listed: []), "pi")
        XCTAssertEqual(AgentRoster.agentName(notifying: "OpenCode is waiting", listed: ["opencode"]), "opencode")
    }

    func test_aLaunch_namesAKnownOrListedProgram_byItsName() {
        XCTAssertEqual(AgentRoster.agentName(launching: "/opt/bin/claude --resume", listed: []), "claude")
        XCTAssertEqual(AgentRoster.agentName(launching: "pi --session abc", listed: []), "pi")
        XCTAssertEqual(AgentRoster.agentName(launching: "opencode --yolo", listed: ["opencode"]), "opencode")
        XCTAssertEqual(AgentRoster.agentName(launching: "OpenCode", listed: ["opencode"]), "OpenCode")
        for listed in ["caf\u{e9}", "cafe\u{301}"] {
            XCTAssertNotNil(AgentRoster.agentName(launching: "/bin/cafe\u{301}", listed: [listed]))
            XCTAssertNotNil(AgentRoster.agentName(launching: "/bin/caf\u{e9}", listed: [listed]))
            XCTAssertNotNil(AgentRoster.agentName(notifying: "Cafe\u{301} is done", listed: [listed]))
            XCTAssertNotNil(AgentRoster.agentName(notifying: "Caf\u{e9} is done", listed: [listed]))
        }
        XCTAssertNil(AgentRoster.agentName(launching: "vim", listed: ["opencode"]))
    }

    func test_builtInAgentsAreRecognizedWithoutConfig() {
        for name in ["agy", "antigravity", "gemini", "cursor-agent", "grok"] {
            XCTAssertEqual(AgentRoster.agentName(launching: "/opt/bin/\(name) --resume", listed: []), name)
            XCTAssertEqual(AgentRoster.agentName(notifying: "\(name.capitalized) is waiting", listed: []), name)
        }
    }

    func test_theWordCursor_isNoAgent_sinceItIsAlsoTheEditorsCommand() {
        XCTAssertNil(AgentRoster.agentName(notifying: "Move the cursor", listed: []))
        XCTAssertNil(AgentRoster.agentName(launching: "cursor .", listed: []))
    }

    func test_antigravityReportKeepsAgyLaunchIdentity() {
        let roster = AgentRoster()
        roster.identify(id, name: AgentRoster.agentName(launching: "agy", listed: []), source: .launch)
        roster.identify(id, name: "antigravity", source: .status)

        XCTAssertEqual(roster.live(id)?.name, "agy")
    }

    func test_antigravityReportSupersedesANameInferredFromATitle() {
        let roster = AgentRoster()
        roster.identify(id, name: "gemini", source: .signal)
        roster.identify(id, name: "antigravity", source: .status)

        XCTAssertEqual(roster.live(id)?.name, "antigravity")
    }

    func test_aNotificationTitle_namingNoAgent_isNoAgent() {
        for title in ["", "build", "btop", "make: done", "pipeline finished", "Copilot", "co-pi-lot"] {
            XCTAssertNil(AgentRoster.agentName(notifying: title, listed: []), "\(title) names no agent")
        }
    }

    func test_aConfiguredProgramWithPunctuation_matchesAsAWholeToken() {
        XCTAssertEqual(AgentRoster.agentName(notifying: "gemini-cli", listed: ["gemini-cli"]), "gemini-cli")
        XCTAssertEqual(AgentRoster.agentName(notifying: "Done: gemini-cli.", listed: ["gemini-cli"]), "gemini-cli")
        XCTAssertEqual(AgentRoster.agentName(notifying: "aider.chat", listed: ["aider.chat"]), "aider.chat")
        XCTAssertNil(AgentRoster.agentName(notifying: "aider", listed: ["aider.chat"]))
    }

    func test_onlyAnAgentStartingOrEnding_changesTheLiveOnes() {
        let roster = AgentRoster()
        var changes = 0
        roster.onLiveChanged = { changes += 1 }

        roster.identify(id, name: nil, source: .status)
        XCTAssertEqual(changes, 1)
        roster.identify(id, name: "claude", source: .status)
        roster.setMessage(id, "Running tests")
        XCTAssertEqual(changes, 1)

        roster.markExited(id, message: "Done")
        XCTAssertEqual(changes, 2)
        roster.drop(id)
        XCTAssertEqual(changes, 2)
    }
}
