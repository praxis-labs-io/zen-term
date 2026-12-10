import ControlProtocol
import ServerKit
import XCTest

@testable import zen

// A pane another Mac started carries no `ZEN_` variables, so zen knows it by its terminal and its server.
final class PaneOnAnotherMacTests: XCTestCase {
    func test_aPaneOnAnotherMac_findsItsAppCaller_byItsTerminal_onTheSameSession() {
        let view = shown(session: nil)

        XCTAssertEqual(
            ConnectionOptions.caller(of: "t7", on: nil, shownIn: view, cwd: "/w"), ControlCaller(pane: 12, cwd: "/w"))
        XCTAssertNil(ConnectionOptions.caller(of: "t7", on: "dev-app", shownIn: view), "another session's t7")
        XCTAssertNil(ConnectionOptions.caller(of: "t8", on: nil, shownIn: view))
        XCTAssertEqual(
            ConnectionOptions.caller(of: "t7", on: "dev-app", shownIn: shown(session: "dev-app"), cwd: "/w"),
            ControlCaller(pane: 12, cwd: "/w"))
    }

    func test_aParentOnTheMacThatAddedThisOne_isFetched_andIsTheHelpersParent() throws {
        let helper = try ServerTerminal.fixture([
            "address": "t2", "parent": "mac-core/t1", "labels": ["zen.parent": "mac-core/t1"],
        ])
        let parent = try ServerTerminal.fixture(["address": "mac-core/t1"])

        XCTAssertEqual(ServerPanes.awayParent(of: "t2", in: [helper]), "mac-core/t1")
        XCTAssertNil(ServerPanes.awayParent(of: "t2", in: [helper, parent]))
        XCTAssertNil(ServerPanes.awayParent(of: nil, in: [helper]))
        let layout = ServerLayout(
            terminals: [helper, parent], machines: [], documents: [], caller: "t2", core: "air-core")
        XCTAssertEqual(ServerListing.parent(of: helper, in: layout)?.address, "mac-core/t1")
    }

    private func shown(session: String?) -> ViewResult {
        let pane = ListResult.Pane(
            token: 12, address: "t7", drawer: nil, title: "", cwd: "/", busy: false, agent: nil, firstTask: nil,
            tabNamed: false)
        let tab = ViewResult.Tab(key: UUID(), id: "w1.t1", title: "", active: true, panes: [pane])
        let space = ViewResult.Workspace(
            key: UUID(), title: "app", folder: "/src/app", machine: nil, configured: true, worktree: nil, active: true,
            tabs: [tab])
        return ViewResult(
            windows: [ViewResult.Window(id: "w1", key: true, workspaces: [space])],
            server: ViewResult.Server(executable: "/Apps/ZenTerm.app/server", session: session))
    }
}
