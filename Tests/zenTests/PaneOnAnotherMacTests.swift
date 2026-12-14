import ControlProtocol
import ServerKit
import XCTest
import ZenTermTestSupport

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

    func test_aParentOnTheMacThatAddedThisOne_isNamedByThisServersRecord_andReachedOnlyByItsAddress() throws {
        let helper = try ServerTerminal.fixture([
            "address": "t2", "parent": "mac-core/t1", "labels": ["zen.parent": "mac-core/t1"],
        ])
        let local = try ServerTerminal.fixture(["address": "t5", "labels": ["zen.name": "lead"]])
        let parent = try ServerTerminal.fixture(["address": "mac-core/t1", "labels": ["zen.name": "lead"]])
        let live = ServerLayout(
            terminals: [helper, local], machines: [ServerMachine(id: "mac2-core", name: "mac2", state: "offline")],
            documents: [], caller: "t2", core: "air-core")
        let panes = ServerPanes(terminals: [helper, local], live: live, shown: nil, awayParent: parent)

        XCTAssertEqual(live.awayParent(of: helper), "mac-core/t1")
        XCTAssertEqual(panes.listing(helper).parentAddress, "mac-core/t1")
        XCTAssertNil(panes.listing(helper).parent)
        XCTAssertEqual(ServerListing.served(helper, in: live).parentAddress, "mac-core/t1", "zen list agrees")
        XCTAssertEqual(try panes.pane(.name("mac-core/t1")).address, "mac-core/t1")
        XCTAssertEqual(panes.terminal(at: "mac-core/t1")?.address, "mac-core/t1", "a wait on it finds its answer")
        XCTAssertEqual(try panes.pane(.name("lead")).address, "t5", "the parent's name is not a pane here")
        let byAddedMachine = try ServerTerminal.fixture([
            "address": "t3", "parent": "mac2/t1", "labels": ["zen.parent": "mac2-core/t1"],
        ])
        let byThisServer = try ServerTerminal.fixture([
            "address": "t4", "parent": "t5", "labels": ["zen.parent": "t5"],
        ])
        XCTAssertNil(live.awayParent(of: byAddedMachine), "an offline added machine is no Mac that added this one")
        XCTAssertNil(live.awayParent(of: byThisServer))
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
