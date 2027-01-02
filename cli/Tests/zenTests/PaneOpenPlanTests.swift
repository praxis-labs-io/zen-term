import ControlProtocol
import Foundation
import LayoutKit
import ServerKit
import XCTest
import ZenTermCore
import ZenTermTestSupport

@testable import zen

final class PaneOpenPlanTests: XCTestCase {
    private let leadTab = UUID().uuidString
    private let workspace = UUID().uuidString

    private var launch: PaneRunPlan.Launch {
        PaneRunPlan.Launch(
            shell: ["/bin/zsh", "-l"], facts: MachineFacts(home: "/home", shell: nil, integration: nil),
            environment: ["PATH": "/usr/bin", "ZEN_SOCK": "/nav.sock", "ZEN_PANE": "1"], appBin: "/App/bin",
            folder: "/caller", controlSocket: "/app/control.sock")
    }

    private func terminal(_ address: String, token: Int, cwd: String = "/launch") throws -> ServerTerminal {
        try ServerTerminal.fixture([
            "address": address, "cwd": cwd,
            "labels": ["zen.pane": String(token), "zen.tab": leadTab, "zen.workspace": workspace],
        ])
    }

    private func panes(
        _ terminals: [ServerTerminal], caller: String? = "t1", machines: [ServerMachine] = [], shown: ViewResult? = nil
    ) -> ServerPanes {
        ServerPanes(
            terminals: terminals,
            live: ServerLayout(terminals: terminals, machines: machines, documents: [], caller: caller, core: nil),
            shown: shown)
    }

    private func shown(environment: [String: String]?, panes shownPanes: [ListResult.Pane] = []) throws -> ViewResult {
        let tab = ViewResult.Tab(
            key: try XCTUnwrap(UUID(uuidString: leadTab)), id: "w1.t1", title: "", active: true, panes: shownPanes,
            environment: environment)
        let space = ViewResult.Workspace(
            key: try XCTUnwrap(UUID(uuidString: workspace)), title: "app", folder: "/src/app", machine: nil,
            configured: true, worktree: ListResult.Worktree(name: "feat", parent: "/src/main"), active: true,
            tabs: [tab])
        return ViewResult(windows: [ViewResult.Window(id: "w1", key: true, workspaces: [space])])
    }

    private func into(machine: String? = nil, holdsCaller: Bool = true) -> PaneOpenPlan.Workspace {
        PaneOpenPlan.Workspace(
            key: workspace, machine: machine, environment: ["STAGE": "dev", "ZEN_PANE": "99"], holdsCaller: holdsCaller)
    }

    private func failure(_ make: () throws -> PaneOpenPlan) -> ZenFailure? {
        do {
            _ = try make()
            return nil
        } catch {
            return error as? ZenFailure
        }
    }

    func test_aSplitIsLabeledBesideItsPaneInItsTab_withTheNextFreeTokenAndNoParent() throws {
        let all = panes([try terminal("t1", token: 1), try terminal("t2", token: 4)])

        let split = try PaneOpenPlan.split(.down, running: nil, beside: .token(4), in: all, launch: launch)

        XCTAssertEqual(split.request.labels[ServerLabel.place], "down:t2")
        XCTAssertEqual(split.request.labels[ServerLabel.tab], leadTab)
        XCTAssertEqual(split.request.labels[ServerLabel.workspace], workspace)
        XCTAssertEqual(split.request.labels[ServerLabel.pane], "5")
        XCTAssertEqual(split.request.environment["ZEN_PANE"], "5")
        XCTAssertNil(split.request.caller, "a split records no parent, as the app's never did")
        XCTAssertEqual(split.besidePane, "t2")
    }

    func test_aShell_restartsInItself_andACommand_dropsToTheShell() throws {
        let all = panes([try terminal("t1", token: 1)])

        let shell = try PaneOpenPlan.split(.right, running: nil, beside: nil, in: all, launch: launch)
        let command = try PaneOpenPlan.split(.right, running: "npm run dev", beside: nil, in: all, launch: launch)

        XCTAssertEqual(shell.request.argv, ["/bin/zsh", "-l"])
        XCTAssertTrue(shell.request.keep)
        XCTAssertEqual(shell.request.restartShell, ["/bin/zsh", "-l"])
        let script = command.request.argv.last ?? ""
        XCTAssertTrue(script.contains("npm run dev"), script)
        XCTAssertTrue(script.contains("exec /bin/zsh"), "a command does not drop to its shell: \(script)")
        XCTAssertTrue(command.request.keep)
        XCTAssertEqual(command.request.restartShell, ["/bin/zsh", "-l"])
        XCTAssertEqual(command.request.environment["PATH"], "/usr/bin:/App/bin")
        XCTAssertEqual(command.request.environment["ZEN_SOCK"], "/nav.sock")
        XCTAssertEqual(command.request.environment["ZEN_CONTROL_SOCK"], "/app/control.sock")
    }

    func test_aSplitStartsInZensFolderBesideTheCaller_andWhereAnotherPaneIs_withItsTabsEnvironment() throws {
        let here = FileManager.default.temporaryDirectory.path
        var inHere = launch
        inHere.folder = here
        let all = panes(
            [try terminal("t1", token: 1), try terminal("t2", token: 2, cwd: "/")],
            shown: try shown(environment: ["STAGE": "dev", "ZEN_PANE": "99"]))

        let besideCaller = try PaneOpenPlan.split(.right, running: nil, beside: nil, in: all, launch: inHere)
        let besideOther = try PaneOpenPlan.split(.right, running: nil, beside: .token(2), in: all, launch: inHere)

        XCTAssertEqual(besideCaller.request.cwd, here)
        XCTAssertEqual(besideOther.request.cwd, "/")
        XCTAssertEqual(besideOther.request.environment["STAGE"], "dev")
        XCTAssertEqual(besideOther.request.environment["ZEN_PANE"], besideOther.request.labels[ServerLabel.pane])
    }

    func test_aSplitBesideAGoneFolder_startsWhereItsWorktreeCameFrom() throws {
        let gone = try terminal("t2", token: 2, cwd: "/gone/\(UUID().uuidString)")
        let all = panes([try terminal("t1", token: 1), gone], shown: try shown(environment: nil))

        let split = try PaneOpenPlan.split(.right, running: nil, beside: .token(2), in: all, launch: launch)

        XCTAssertEqual(split.request.cwd, "/src/main")
    }

    func test_aSplitOutsideAPane_needsItsPaneNamed() {
        let all = panes([], caller: nil)

        let refusal = failure { try PaneOpenPlan.split(.right, running: nil, beside: nil, in: all, launch: launch) }

        XCTAssertEqual(refusal?.code, .badRequest)
    }

    func test_aSplitBesideAFloat_isRefusedAsTheAppRefusesIt() throws {
        var float = try XCTUnwrap(try terminal("t2", token: 2).labels)
        float["zen.place"] = "float"
        let all = panes([
            try terminal("t1", token: 1),
            try ServerTerminal.fixture(["address": "t2", "cwd": "/", "labels": float]),
        ])

        let refusal = failure {
            try PaneOpenPlan.split(.right, running: nil, beside: .token(2), in: all, launch: launch)
        }

        XCTAssertEqual(refusal?.code, .badRequest)
        XCTAssertEqual(refusal?.message.contains("a float does not split"), true)
    }

    func test_withNoApp_aSplitBesideADrawerItsLayoutHolds_isRefused() throws {
        let drawer = try terminal("t2", token: 2)
        let tab = LayoutDocument.Tab(
            key: try XCTUnwrap(UUID(uuidString: leadTab)), name: nil,
            panes: .leaf(LayoutDocument.Terminal(cwd: "/", terminal: "t1")),
            drawers: LayoutDocument.Drawers(bottom: LayoutDocument.Terminal(cwd: "/", terminal: "t2")), floats: [],
            recipe: nil)
        let document = LayoutDocument(workspaces: [
            LayoutDocument.Workspace(
                key: try XCTUnwrap(UUID(uuidString: workspace)), folder: "/", configured: false, name: nil,
                pinnedName: nil, worktree: nil, tabs: [tab])
        ])
        let terminals = [try terminal("t1", token: 1), drawer]
        let all = ServerPanes(
            terminals: terminals,
            live: ServerLayout(
                terminals: terminals, machines: [], documents: [ServerLayout.Held(machine: nil, document: document)],
                caller: "t1", core: nil),
            shown: nil)

        let refusal = failure {
            try PaneOpenPlan.split(.down, running: nil, beside: .token(2), in: all, launch: launch)
        }

        XCTAssertEqual(refusal?.message.contains("a drawer does not split"), true)
    }

    func test_aSplitOfAnOfflineMachinesPane_isRefusedAsTheAppRefusesIt() throws {
        let offline = [ServerMachine(id: "air-core", name: "air", state: "unreachable")]
        let airPane = ListResult.Pane(
            token: 9, address: "air/t7", drawer: nil, title: "", cwd: "/", busy: false, agent: nil, firstTask: nil,
            tabNamed: false)
        let all = panes(
            [try terminal("t1", token: 1)], machines: offline,
            shown: try shown(environment: nil, panes: [airPane]))

        let byAddress = failure {
            try PaneOpenPlan.split(.right, running: nil, beside: .name("air/t7"), in: all, launch: launch)
        }
        let byToken = failure {
            try PaneOpenPlan.split(.right, running: nil, beside: .token(9), in: all, launch: launch)
        }

        XCTAssertEqual(byAddress?.message, "air is not connected, so its workspaces can't change.")
        XCTAssertEqual(byToken?.message, "air is not connected, so its workspaces can't change.")
    }

    func test_aTabIsKeyedAnew_inItsWorkspace_withItsEnvironment() throws {
        let all = panes([try terminal("t1", token: 3)])

        let tab = try PaneOpenPlan.tab(running: nil, in: into(), cwd: nil, panes: all, launch: launch)

        XCTAssertEqual(tab.request.labels[ServerLabel.place], "tab")
        XCTAssertNotEqual(tab.request.labels[ServerLabel.tab], leadTab)
        XCTAssertNotNil(tab.request.labels[ServerLabel.tab].flatMap(UUID.init(uuidString:)))
        XCTAssertEqual(tab.request.labels[ServerLabel.workspace], workspace)
        XCTAssertEqual(tab.request.labels[ServerLabel.pane], "4")
        XCTAssertEqual(tab.request.environment["STAGE"], "dev")
        XCTAssertEqual(tab.request.environment["ZEN_PANE"], "4")
        XCTAssertNil(tab.besidePane)
    }

    func test_aTabStartsInZensFolderInTheCallersWorkspace_elseHome_andAnAskedFolderOverEither() throws {
        let all = panes([try terminal("t1", token: 1)])

        let callers = try PaneOpenPlan.tab(running: nil, in: into(), cwd: nil, panes: all, launch: launch)
        let other = try PaneOpenPlan.tab(
            running: nil, in: into(holdsCaller: false), cwd: nil, panes: all, launch: launch)
        let asked = try PaneOpenPlan.tab(running: nil, in: into(), cwd: "/asked", panes: all, launch: launch)

        XCTAssertEqual(callers.request.cwd, "/caller")
        XCTAssertEqual(other.request.cwd, "/home")
        XCTAssertEqual(asked.request.cwd, "/asked")
    }

    func test_aTabInAnOfflineMachinesWorkspace_isRefusedAsTheAppRefusesIt() throws {
        let offline = [ServerMachine(id: "air-core", name: "air", state: "needs_login")]
        let all = panes([try terminal("t1", token: 1)], machines: offline)

        let refusal = failure {
            try PaneOpenPlan.tab(running: nil, in: into(machine: "air"), cwd: nil, panes: all, launch: launch)
        }

        XCTAssertEqual(refusal?.message, "air is not connected, so its workspaces can't change.")
    }

    func test_aSplitOfAnotherMachinesPane_runsThere_besideItsAddressThere_withNoTokenOrZenVariables() throws {
        let air = [
            ServerMachine(
                id: "air-core", name: "air", state: "connected",
                facts: ServerMachineFacts(home: "/home/drew", shell: ["/usr/bin/fish"], integration: nil))
        ]
        let airPane = try ServerTerminal.fixture([
            "address": "air/t7", "cwd": "/home/drew/app",
            "labels": ["zen.pane": "3", "zen.tab": leadTab, "zen.workspace": workspace],
        ])
        let all = panes([try terminal("t1", token: 1), airPane], machines: air, shown: try shown(environment: nil))

        let plan = try PaneOpenPlan.split(.down, running: nil, beside: .name("air/t7"), in: all, launch: launch)

        XCTAssertEqual(plan.request.on, "air")
        XCTAssertEqual(plan.request.labels["zen.place"], "down:t7")
        XCTAssertEqual(plan.request.labels["zen.tab"], leadTab)
        XCTAssertNil(plan.token, "a token here may name a live pane on air")
        XCTAssertEqual(plan.request.cwd, "/home/drew/app")
        XCTAssertEqual(plan.request.environment.keys.filter { $0.hasPrefix("ZEN_") }, [])
        XCTAssertEqual(plan.request.restartShell?.first, "/usr/bin/fish")
    }

    func test_aTabInAnotherMachinesWorkspace_runsThere_inItsHomeOrTheAskedFolder() throws {
        let air = [
            ServerMachine(
                id: "air-core", name: "air", state: "connected",
                facts: ServerMachineFacts(home: "/home/drew", shell: ["/usr/bin/fish"], integration: nil))
        ]
        let all = panes([try terminal("t1", token: 1)], machines: air)
        let there = into(machine: "air", holdsCaller: false)

        let home = try PaneOpenPlan.tab(running: nil, in: there, cwd: nil, panes: all, launch: launch)
        let asked = try PaneOpenPlan.tab(running: nil, in: there, cwd: "/srv/app", panes: all, launch: launch)
        let underHome = try PaneOpenPlan.tab(running: nil, in: there, cwd: "~/app", panes: all, launch: launch)

        XCTAssertEqual(home.request.on, "air")
        XCTAssertEqual(home.request.cwd, "/home/drew")
        XCTAssertEqual(asked.request.cwd, "/srv/app")
        XCTAssertEqual(underHome.request.cwd, "/home/drew/app", "~ named this Mac's home on air")
        XCTAssertEqual(home.request.labels["zen.workspace"], workspace)
        XCTAssertNil(home.token)
        XCTAssertEqual(home.request.environment["STAGE"], "dev")
        XCTAssertNil(home.request.environment["ZEN_PANE"])
    }

    func test_aWorkspaceIsKeyedAnew_atItsFolderOrHome_titledWhenGivenOne() throws {
        let all = panes([try terminal("t1", token: 1)])

        let titled = PaneOpenPlan.workspace(at: "/src/new", title: " scratch ", panes: all, launch: launch)
        let plain = PaneOpenPlan.workspace(at: nil, title: "  ", panes: all, launch: launch)

        XCTAssertEqual(titled.request.labels[ServerLabel.place], "workspace")
        XCTAssertNotEqual(titled.request.labels[ServerLabel.workspace], workspace)
        XCTAssertNotNil(titled.request.labels[ServerLabel.workspace].flatMap(UUID.init(uuidString:)))
        XCTAssertNotNil(titled.request.labels[ServerLabel.tab].flatMap(UUID.init(uuidString:)))
        XCTAssertEqual(titled.request.labels[ServerLabel.title], "scratch")
        XCTAssertEqual(titled.request.cwd, "/src/new")
        XCTAssertNil(plain.request.labels[ServerLabel.title])
        XCTAssertEqual(plain.request.cwd, "/home")
    }

    func test_aNewWorkspaceNamesTheWorkspaceItWasAskedFrom_andNoneOutsideAPane() throws {
        let terminals = [try terminal("t1", token: 1)]

        let asked = PaneOpenPlan.workspace(at: nil, title: nil, panes: panes(terminals), launch: launch)
        let outside = PaneOpenPlan.workspace(at: nil, title: nil, panes: panes(terminals, caller: nil), launch: launch)

        XCTAssertEqual(asked.request.labels["zen.opened-from"], workspace)
        XCTAssertNil(outside.request.labels["zen.opened-from"])
    }

    func test_aPaneTheAppShowsInAnotherWorkspaceThanItsLabel_opensFromTheOneShowingIt() throws {
        let moved = try ServerTerminal.fixture([
            "address": "t1", "cwd": "/launch",
            "labels": ["zen.pane": "1", "zen.tab": leadTab, "zen.workspace": UUID().uuidString],
        ])
        let pane = ListResult.Pane(token: 1, address: "t1", drawer: nil, title: "", cwd: "/", busy: false, agent: nil)
        let all = panes([moved], shown: try shown(environment: nil, panes: [pane]))

        let made = PaneOpenPlan.workspace(at: nil, title: nil, panes: all, launch: launch)
        let split = try PaneOpenPlan.split(.right, running: nil, beside: nil, in: all, launch: launch)

        XCTAssertEqual(made.request.labels["zen.opened-from"], workspace)
        XCTAssertEqual(split.request.labels[ServerLabel.workspace], workspace)
    }

    func test_aNewWorkspacesTitleIsLabeledOnOneLine() throws {
        let all = panes([try terminal("t1", token: 1)])

        let titled = PaneOpenPlan.workspace(at: "/src", title: "my\napp\n", panes: all, launch: launch)

        XCTAssertEqual(titled.request.labels[ServerLabel.title], "my app")
    }

    func test_theOpenTakesTheTokenItsReservationAnswers() throws {
        let all = panes([try terminal("t1", token: 1)])

        let split = try PaneOpenPlan.split(.right, running: nil, beside: nil, in: all, launch: launch) { $0 + 5 }

        XCTAssertEqual(split.request.labels[ServerLabel.pane], "7")
        XCTAssertEqual(split.request.environment["ZEN_PANE"], "7")
    }
}

extension ZenFailure {
    fileprivate var code: ControlErrorCode? {
        ControlErrorCode.allCases.first { message.hasSuffix("(\($0.rawValue))") }
    }
}
