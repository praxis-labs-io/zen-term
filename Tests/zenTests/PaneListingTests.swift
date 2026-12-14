import ControlProtocol
import Foundation
import ServerKit
import XCTest
import ZenTermTestSupport

@testable import zen

final class PaneListingTests: XCTestCase {
    func test_anAgentIsNamedWithTheAppsWord_notTheOneItReports() throws {
        let named = { (app: String) in
            PaneListing.pane(of: try ServerTerminal.fixture(["status": ["state": "idle", "app": app]]), startedOn: nil)
                .agent?.name
        }

        XCTAssertEqual(try named("claude-code"), "claude")
        XCTAssertEqual(try named("codex"), "codex")
        XCTAssertEqual(try named("aider"), "aider")
    }

    func test_anAgentAtWorkOnAnotherMachine_isListedByItsAddress_busy_withItsReportAndNamedParent() throws {
        let agent = try ServerTerminal.fixture([
            "address": "air/t7", "title": "claude",
            "labels": ["zen.pane": "31", "zen.name": "review"],
            "status": ["state": "blocked", "kind": "permission", "app": "claude", "title": "Edit", "msg": "Allow?"],
            "turn": 3,
            "foreground": ["pid": 52, "name": "2.1.37", "argv": ["claude"], "cwd": "/repo", "shell": false],
        ])
        let parent = try ServerTerminal.fixture(["address": "t2", "labels": ["zen.pane": "4"]])

        let pane = PaneListing.pane(
            of: agent, startedOn: nil, parent: parent, placement: PaneListing.Placement(float: true, tabNamed: true))

        XCTAssertEqual(
            pane,
            ListResult.Pane(
                token: nil, address: "air/t7", drawer: nil, float: true, title: "claude", cwd: "/repo", busy: true,
                process: ListResult.Process(pid: 52, program: "claude"),
                agent: ListResult.Agent(
                    name: "claude", state: .waiting, status: .blocked, kind: .permission, msg: "Allow?", title: "Edit"),
                name: "review", parent: 4, parentAddress: "t2", tabNamed: true))
        XCTAssertEqual(agent.turn, 3)
    }

    func test_aShellInFront_isNotBusy_andATerminalWithNoPaneLabel_hasNoToken() throws {
        let shell = try ServerTerminal.fixture([
            "foreground": ["pid": 41, "name": "zsh", "argv": ["-zsh"], "cwd": "", "shell": true]
        ])

        let pane = PaneListing.pane(of: shell, startedOn: nil)

        XCTAssertFalse(pane.busy)
        XCTAssertNil(pane.token)
        XCTAssertEqual(pane.argument, "t7")
        XCTAssertEqual(pane.cwd, "/launch", "an unread folder hid the launch folder")
    }

    func test_anEndedParent_isNoParent_andAnEndedProgramReportsNothing() throws {
        let ended = try ServerTerminal.fixture([
            "state": "finished", "reason": "exited", "exit_code": 0,
            "status": ["state": "working"],
            "foreground": ["pid": 52, "name": "node", "argv": [], "cwd": "/repo", "shell": false],
        ])
        let parent = try ServerTerminal.fixture(["state": "finished", "labels": ["zen.pane": "4"]])

        let pane = PaneListing.pane(of: ended, startedOn: nil, parent: parent)

        XCTAssertNil(pane.parent)
        XCTAssertNil(pane.parentAddress)
        XCTAssertFalse(pane.busy)
        XCTAssertNil(pane.agent)
        XCTAssertNil(pane.process)
    }
}
