import ControlProtocol
import Foundation
import ServerKit
import XCTest

@testable import zen

final class PaneListingTests: XCTestCase {
    private func terminal(_ fields: [String: Any]) throws -> ServerTerminal {
        let base: [String: Any] = [
            "address": "t7", "state": "live", "pid": 41, "argv": ["/bin/zsh", "-l"], "cwd": "/launch",
            "labels": [:], "cols": 80, "rows": 24, "title": "",
        ]
        let json = try JSONSerialization.data(withJSONObject: base.merging(fields) { $1 })
        return try JSONDecoder().decode(ServerTerminal.self, from: json)
    }

    func test_anAgentAtWork_isListedByItsTokenAndAddress_busy_withItsReportAndNamedParent() throws {
        let agent = try terminal([
            "address": "air/t7", "title": "claude",
            "labels": ["zen.pane": "31", "zen.name": "review"],
            "status": ["state": "blocked", "kind": "permission", "app": "claude", "title": "Edit", "msg": "Allow?"],
            "turn": 3,
            "foreground": ["pid": 52, "name": "claude", "argv": ["claude"], "cwd": "/repo", "shell": false],
        ])
        let parent = try terminal(["address": "t2", "labels": ["zen.pane": "4"]])

        let pane = PaneListing.pane(
            of: agent, parent: parent, placement: PaneListing.Placement(float: true, tabNamed: true))

        XCTAssertEqual(
            pane,
            ListResult.Pane(
                token: 31, address: "air/t7", drawer: nil, float: true, title: "claude", cwd: "/repo", busy: true,
                process: ListResult.Process(pid: 52, program: "claude"),
                agent: ListResult.Agent(
                    name: "claude", state: .waiting, status: .blocked, kind: .permission, msg: "Allow?", title: "Edit"),
                name: "review", parent: 4, parentAddress: "t2", tabNamed: true))
        XCTAssertEqual(agent.turn, 3)
    }

    func test_aShellInFront_isNotBusy_andATerminalWithNoPaneLabel_hasNoToken() throws {
        let shell = try terminal([
            "foreground": ["pid": 41, "name": "zsh", "argv": ["-zsh"], "cwd": "", "shell": true]
        ])

        let pane = PaneListing.pane(of: shell)

        XCTAssertFalse(pane.busy)
        XCTAssertNil(pane.token)
        XCTAssertEqual(pane.argument, "t7")
        XCTAssertEqual(pane.cwd, "/launch", "an unread folder hid the launch folder")
    }

    func test_anEndedParent_isNoParent_andAnEndedProgramReportsNothing() throws {
        let ended = try terminal([
            "state": "finished", "reason": "exited", "exit_code": 0,
            "status": ["state": "working"],
            "foreground": ["pid": 52, "name": "node", "argv": [], "cwd": "/repo", "shell": false],
        ])
        let parent = try terminal(["state": "finished", "labels": ["zen.pane": "4"]])

        let pane = PaneListing.pane(of: ended, parent: parent)

        XCTAssertNil(pane.parent)
        XCTAssertNil(pane.parentAddress)
        XCTAssertFalse(pane.busy)
        XCTAssertNil(pane.agent)
        XCTAssertNil(pane.process)
    }
}
