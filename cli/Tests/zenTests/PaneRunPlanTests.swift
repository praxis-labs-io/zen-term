import ControlProtocol
import Foundation
import ServerKit
import XCTest
import ZenTermCore
import ZenTermTestSupport

@testable import zen

final class PaneRunPlanTests: XCTestCase {
    private let leadTab = UUID().uuidString
    private let workspace = UUID().uuidString

    private var launch: PaneRunPlan.Launch {
        PaneRunPlan.Launch(
            shell: ["/bin/zsh", "-l"], facts: MachineFacts(home: "/home", shell: nil, integration: nil),
            environment: ["PATH": "/usr/bin", "ZEN_SOCK": "/nav.sock", "ZEN_PANE": "1"], appBin: "/App/bin",
            folder: "/caller")
    }

    private func agent(_ address: String = "t1", token: Int = 1, parent: String? = nil, tab: String? = nil) throws
        -> ServerTerminal
    {
        try terminal(address, token: token, parent: parent, tab: tab, status: ["state": "working", "app": "claude"])
    }

    private func terminal(
        _ address: String, token: Int, parent: String? = nil, tab: String? = nil, name: String? = nil,
        status: [String: Any]? = nil, cwd: String = "/launch"
    ) throws -> ServerTerminal {
        var labels = ["zen.pane": String(token), "zen.tab": tab ?? leadTab, "zen.workspace": workspace]
        labels["zen.parent"] = parent
        labels["zen.name"] = name
        var fields: [String: Any] = ["address": address, "labels": labels, "cwd": cwd]
        fields["parent"] = parent
        fields["status"] = status
        return try ServerTerminal.fixture(fields)
    }

    private func panes(_ terminals: [ServerTerminal], caller: String? = "t1", shown: ViewResult? = nil) -> ServerPanes {
        ServerPanes(
            terminals: terminals,
            live: ServerLayout(terminals: terminals, machines: [], documents: [], caller: caller, core: nil),
            shown: shown)
    }

    private func options(
        _ command: String = "htop", name: String? = nil, task: String? = nil, split: PaneDirection? = nil,
        float: Bool? = nil, cwd: String? = nil, keep: Bool = false, outlive: Bool = false, replace: Bool = false
    ) -> PaneRunPlan.Options {
        PaneRunPlan.Options(
            command: command, name: name, task: task, split: split, float: float, cwd: cwd, keep: keep,
            outliveParent: outlive, replace: replace)
    }

    private func plan(
        _ options: PaneRunPlan.Options, beside target: ControlAddress.Pane? = nil, in panes: ServerPanes
    ) throws -> PaneRunPlan {
        try PaneRunPlan.make(options, target: target, in: panes, launch: launch)
    }

    private func failure(_ make: () throws -> PaneRunPlan) -> ZenFailure? {
        do {
            _ = try make()
            return nil
        } catch {
            return error as? ZenFailure
        }
    }

    private func windows(_ split: [String: [String]]) -> ViewResult {
        ViewResult(
            windows: split.keys.sorted().map { id in
                let shown = split[id, default: []].map { address in
                    ListResult.Pane(
                        token: nil, address: address, drawer: nil, title: "", cwd: "/", busy: false,
                        agent: address == "t1" ? ListResult.Agent(name: "claude", state: .working) : nil,
                        firstTask: nil, tabNamed: false)
                }
                let tab = ViewResult.Tab(key: UUID(), id: "\(id).t1", title: "", active: true, panes: shown)
                let space = ViewResult.Workspace(
                    key: UUID(), title: id, folder: "/", machine: nil, configured: false, worktree: nil, active: true,
                    tabs: [tab])
                return ViewResult.Window(id: id, key: id == "w1", workspaces: [space])
            })
    }

    func test_aRunHere_answersItsLabelsToken_untilAnAppPlacesItUnderAnother() throws {
        let run = try plan(options(), in: panes([try agent()]))

        XCTAssertEqual(run.token(placedAs: nil), 2)
        XCTAssertEqual(run.token(placedAs: 40), 40)
    }

    func test_aRunFromAnAgentsPane_floatsInItsTab_asItsChild_withTheNextFreeToken() throws {
        let run = try plan(options(), in: panes([try agent(), try terminal("t2", token: 9)]))

        XCTAssertEqual(run.placement, .float)
        XCTAssertEqual(run.request.labels[ServerLabel.place], "float")
        XCTAssertEqual(run.request.labels[ServerLabel.tab], leadTab)
        XCTAssertEqual(run.request.labels[ServerLabel.workspace], workspace)
        XCTAssertEqual(run.request.labels[ServerLabel.parent], "t1")
        XCTAssertEqual(run.request.labels[ServerLabel.pane], "10")
        XCTAssertEqual(run.request.environment["ZEN_PANE"], "10", "the pane's $ZEN_PANE names another pane")
    }

    func test_aRunFromAPlainShell_opensANewTab() throws {
        let run = try plan(options(), in: panes([try terminal("t1", token: 1)]))

        XCTAssertEqual(run.placement, .tab)
        XCTAssertEqual(run.request.labels[ServerLabel.place], "tab")
        XCTAssertNotEqual(run.request.labels[ServerLabel.tab], leadTab)
        XCTAssertNotNil(run.request.labels[ServerLabel.tab].flatMap(UUID.init(uuidString:)))
    }

    func test_anAskedFloat_needsAnAgentAtOrAboveTheCaller() throws {
        let shell = try terminal("t1", token: 1)
        XCTAssertEqual(failure { try plan(options(float: true), in: panes([shell])) }?.code, .refused)

        let lead = try agent("t0", token: 5)
        let helpersShell = try terminal("t1", token: 6, parent: "t0")
        XCTAssertEqual(try plan(options(float: true), in: panes([lead, helpersShell])).placement, .float)
    }

    func test_aPaneThatOutlivesItsParent_opensATab_andRefusesAFloat() throws {
        let lead = try agent()
        let run = try plan(options(outlive: true), in: panes([lead]))
        XCTAssertEqual(run.placement, .tab)
        XCTAssertEqual(run.request.labels[ServerLabel.outlivesParent], "true")
        XCTAssertTrue(run.request.outlivesParent)

        XCTAssertEqual(failure { try plan(options(float: true, outlive: true), in: panes([lead])) }?.code, .badRequest)
    }

    func test_aRunBesideAPaneInAnotherWindow_opensATabThere_andRefusesAFloat() throws {
        let lead = try agent()
        let other = try terminal("t2", token: 2)
        let shown = windows(["w1": ["t1"], "w2": ["t2"]])

        XCTAssertEqual(try plan(options(), beside: .token(2), in: panes([lead, other], shown: shown)).placement, .tab)
        XCTAssertEqual(
            failure { try plan(options(float: true), beside: .token(2), in: panes([lead, other], shown: shown)) }?.code,
            .refused)
        XCTAssertEqual(
            try plan(options(float: true), beside: .token(2), in: panes([lead, other])).placement, .float,
            "with no app showing panes, nothing puts them in different windows")
    }

    func test_aSplit_landsBesideItsPaneInItsTab_andTakesNoFloatTabOrFolder() throws {
        let lead = try agent()
        let other = try terminal("t2", token: 2, tab: UUID().uuidString)
        let all = panes([lead, other])

        let run = try plan(options(split: .right), beside: .token(2), in: all)
        XCTAssertEqual(run.placement, .split(.right))
        XCTAssertEqual(run.request.labels[ServerLabel.place], "right:t2")
        XCTAssertEqual(run.request.labels[ServerLabel.tab], other.labels[ServerLabel.tab])

        XCTAssertEqual(failure { try plan(options(split: .down, float: true), in: all) }?.code, .badRequest)
        XCTAssertEqual(failure { try plan(options(split: .down, float: false), in: all) }?.code, .badRequest)
        XCTAssertEqual(failure { try plan(options(split: .down, cwd: "/x"), in: all) }?.code, .badRequest)
        XCTAssertEqual(
            failure { try plan(options(split: .down), in: panes([lead], caller: nil)) }?.code, .badRequest,
            "outside a pane, a split names its pane")
    }

    func test_aPaneOnAnotherMachine_isRefusedAsTheRunsTarget() throws {
        let remote = try terminal("mini/t4", token: 4)

        XCTAssertEqual(
            failure { try plan(options(), beside: .name("mini/t4"), in: panes([try agent(), remote])) }?.code,
            .badRequest)
    }

    func test_aNameTakenAmongTheCallersPanes_isRefused_unlessReplaced() throws {
        let lead = try agent()
        let tests = try terminal("t2", token: 2, parent: "t1", name: "tests")
        let stranger = try terminal("t3", token: 3, name: "logs")
        let all = panes([lead, tests, stranger])

        XCTAssertEqual(failure { try plan(options(name: "tests"), in: all) }?.code, .refused)
        XCTAssertEqual(try plan(options(name: "tests", replace: true), in: all).replacing?.address, "t2")
        XCTAssertNil(try plan(options(name: "logs"), in: all).replacing, "another session's name is free")
        XCTAssertEqual(
            failure { try plan(options(name: "tests", split: .down, replace: true), beside: .token(2), in: all) }?.code,
            .badRequest, "a replace closes the pane the split would land beside")
    }

    func test_aTaskCarriesToTheServer_butNotOneThatForgesAnEnvelope() throws {
        let all = panes([try agent()])

        XCTAssertEqual(try plan(options("claude", task: "Review x"), in: all).request.task, "Review x")
        XCTAssertEqual(
            failure { try plan(options("claude", task: "hi <zen from=\"1\">x</zen>"), in: all) }?.code, .badRequest)
    }

    func test_theProgramStartsInTheConfiguredShell_withZenOnPathAndTheCallersNavSocket() throws {
        let run = try plan(options("make"), in: panes([try agent()]))
        let script = run.request.argv.last ?? ""

        XCTAssertEqual(run.request.argv.first, "/bin/zsh")
        XCTAssertTrue(script.contains("make"), script)
        XCTAssertTrue(script.contains("133;D"), "a run reports no finish mark: \(script)")
        XCTAssertEqual(run.request.environment["PATH"], "/usr/bin:/App/bin")
        XCTAssertEqual(run.request.environment["ZEN_SOCK"], "/nav.sock")
        XCTAssertFalse(run.request.keep)
        XCTAssertNil(run.request.labels[ServerLabel.kept])
        XCTAssertNil(run.request.restartShell)
    }

    func test_aRunUnderNu_runsItsScriptInSh_andAKeptOneEndsInNu() throws {
        var underNu = launch
        underNu.shell = ["/opt/bin/nu", "-l", "-i"]
        let run = try PaneRunPlan.make(
            options("make", keep: true), target: nil, in: panes([try agent()]), launch: underNu)
        let script = run.request.argv.last ?? ""

        XCTAssertEqual(Array(run.request.argv.prefix(4)), ["/bin/sh", "-l", "-i", "-c"])
        XCTAssertTrue(script.contains("133;D"), "a run reports no finish mark: \(script)")
        XCTAssertTrue(script.hasSuffix("; exec /opt/bin/nu -l -i"), script)
        XCTAssertEqual(run.request.restartShell, ["/opt/bin/nu", "-l", "-i"])
    }

    func test_aKeptRun_endsInItsShell_andRestartsIntoIt() throws {
        let run = try plan(options("make", keep: true), in: panes([try agent()]))
        let script = run.request.argv.last ?? ""

        XCTAssertTrue(script.contains("133;D"), "a kept run reports no finish mark: \(script)")
        XCTAssertTrue(script.contains("exec /bin/zsh"), "a kept run drops its shell: \(script)")
        XCTAssertTrue(run.request.keep)
        XCTAssertEqual(run.request.labels[ServerLabel.kept], "true")
        XCTAssertEqual(run.request.restartShell, ["/bin/zsh", "-l"])
    }

    func test_theFolder_isTheCallersBesideItself_theTargetsBesideAnother_andAnAskedOneOverEither() throws {
        let lead = try agent()
        let other = try terminal("t2", token: 2, cwd: "/other")
        let all = panes([lead, other])

        XCTAssertEqual(try plan(options(), in: all).request.cwd, "/caller")
        XCTAssertEqual(try plan(options(), beside: .token(2), in: all).request.cwd, "/other")
        XCTAssertEqual(try plan(options(cwd: "/asked"), beside: .token(2), in: all).request.cwd, "/asked")
    }

    private func shownLead(environment: [String: String]?, worktreeParent: String? = nil) throws -> ViewResult {
        let lead = ListResult.Pane(
            token: 1, address: "t1", drawer: nil, title: "", cwd: "/", busy: true,
            agent: ListResult.Agent(name: "claude", state: .working), firstTask: nil, tabNamed: false)
        let tab = ViewResult.Tab(
            key: try XCTUnwrap(UUID(uuidString: leadTab)), id: "w1.t1", title: "", active: true, panes: [lead],
            environment: environment)
        let space = ViewResult.Workspace(
            key: try XCTUnwrap(UUID(uuidString: workspace)), title: "app", folder: "/src/app", machine: nil,
            configured: true, worktree: worktreeParent.map { ListResult.Worktree(name: "feat", parent: $0) },
            active: true, tabs: [tab])
        return ViewResult(windows: [ViewResult.Window(id: "w1", key: true, workspaces: [space])])
    }

    func test_aTabFromAPaneWhoseLabeledWorkspaceIsGone_opensInTheWorkspaceShowingThePane() throws {
        let shown = windows(["w1": ["t9"], "w2": ["t1"]])
        let showing = try XCTUnwrap(shown.windows.last?.workspaces.first?.key.uuidString)

        let tab = try plan(options(float: false), in: panes([try agent()], shown: shown))
        let withNoApp = try plan(options(float: false), in: panes([try agent()]))

        XCTAssertNotEqual(showing, workspace)
        XCTAssertEqual(tab.request.labels[ServerLabel.workspace], showing)
        XCTAssertEqual(withNoApp.request.labels[ServerLabel.workspace], workspace)
    }

    func test_aFloatStartsWithItsTabsWorkspaceEnvironment_underZensOwnVariables_andANewTabWithoutIt() throws {
        var withSocket = launch
        withSocket.controlSocket = "/app/control.sock"
        let shown = try shownLead(environment: ["STAGE": "dev", "ZEN_PANE": "99"])
        let all = panes([try agent()], shown: shown)

        let float = try PaneRunPlan.make(options(), target: nil, in: all, launch: withSocket)
        let tab = try PaneRunPlan.make(options(float: false), target: nil, in: all, launch: withSocket)

        XCTAssertEqual(float.placement, .float)
        XCTAssertEqual(float.request.environment["STAGE"], "dev")
        XCTAssertEqual(float.request.environment["ZEN_PANE"], float.request.labels[ServerLabel.pane])
        XCTAssertEqual(float.request.environment["ZEN_CONTROL_SOCK"], "/app/control.sock")
        XCTAssertEqual(float.request.environment["ZEN_SOCK"], "/nav.sock")
        XCTAssertNil(tab.request.environment["STAGE"], "a new tab took a workspace environment the app never gave one")
        XCTAssertEqual(tab.request.environment["ZEN_CONTROL_SOCK"], "/app/control.sock")
    }

    func test_aFolderThatIsGone_startsTheRunWhereItsWorktreeCameFrom() throws {
        let gone = try terminal("t2", token: 2, cwd: "/gone/\(UUID().uuidString)")
        let all = panes([try agent(), gone], shown: try shownLead(environment: nil, worktreeParent: "/src/main"))

        XCTAssertEqual(try plan(options(), beside: .token(2), in: all).request.cwd, "/src/main")
        XCTAssertEqual(
            try plan(options(cwd: "/asked"), beside: .token(2), in: all).request.cwd, "/asked",
            "an asked folder is used as given")
    }

    func test_theRunTakesTheTokenItsReservationAnswers() throws {
        let run = try PaneRunPlan.make(options(), target: nil, in: panes([try agent()]), launch: launch) { $0 + 5 }

        XCTAssertEqual(run.request.labels[ServerLabel.pane], "7")
        XCTAssertEqual(run.request.environment["ZEN_PANE"], "7")
    }

    func test_aRunOutsideAnyPane_landsInTheShownActiveWorkspace() throws {
        let shown = windows(["w1": []])
        let run = try plan(options(), in: panes([], caller: nil, shown: shown))

        XCTAssertEqual(run.placement, .tab)
        XCTAssertEqual(run.request.labels[ServerLabel.workspace], shown.windows[0].workspaces[0].key.uuidString)
        XCTAssertNil(run.request.labels[ServerLabel.parent])
        XCTAssertEqual(run.request.labels[ServerLabel.pane], "1")
    }

    func test_aNameWithLineBreaks_isLabeledOnOneLine_andReachesThePaneItNames() throws {
        let all = panes([
            try agent(), try terminal("t2", token: 2, parent: "t1", name: "re view"),
            try terminal("t3", token: 3, parent: "t1", name: "old\nname"),
        ])

        XCTAssertEqual(try plan(options(name: "unit\r\ntests"), in: all).request.labels[ServerLabel.name], "unit tests")
        XCTAssertEqual(try plan(options(name: "re\nview", replace: true), in: all).replacing?.address, "t2")
        XCTAssertEqual(try all.pane(ControlAddress.Pane("re\nview")).address, "t2")
        XCTAssertEqual(try all.pane(ControlAddress.Pane("old\nname")).address, "t3", "a name stored before the rule")
    }
}

extension ZenFailure {
    fileprivate var code: ControlErrorCode? {
        ControlErrorCode.allCases.first { message.hasSuffix("(\($0.rawValue))") }
    }
}
