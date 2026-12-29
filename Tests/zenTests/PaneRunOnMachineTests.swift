import ControlProtocol
import Foundation
import LayoutKit
import ServerKit
import XCTest
import ZenTermTestSupport

@testable import zen

final class PaneRunOnMachineTests: XCTestCase {
    private let core = "mac-core"
    private let air = ServerMachine(
        id: "air-core", name: "air", state: "connected",
        facts: ServerMachineFacts(home: "/home/drew", shell: ["/usr/bin/fish"], integration: "/opt/zen"))

    private let callerTab = UUID().uuidString
    private let callerWorkspace = UUID().uuidString

    private func caller(cwd: String = "/Users/drew/code/app", agent: Bool = true) throws -> ServerTerminal {
        var fixture: [String: Any] = [
            "address": "t1", "cwd": cwd,
            "labels": ["zen.pane": "4", "zen.tab": callerTab, "zen.workspace": callerWorkspace],
        ]
        if agent { fixture["status"] = ["state": "working", "app": "claude"] }
        return try ServerTerminal.fixture(fixture)
    }

    private func panes(_ terminals: [ServerTerminal], caller: String? = "t1") -> ServerPanes {
        ServerPanes(
            terminals: terminals,
            live: ServerLayout(terminals: terminals, machines: [air], documents: [], caller: caller, core: core))
    }

    private func workspace(_ folder: String) -> LayoutDocument.Workspace {
        LayoutDocument.Workspace(
            key: UUID(), folder: folder, configured: false, name: nil, pinnedName: nil, worktree: nil, tabs: [])
    }

    private func options(
        cwd: String? = nil, float: Bool? = false, split: PaneDirection? = nil, outliveParent: Bool = false
    ) -> PaneRunPlan.Options {
        PaneRunPlan.Options(
            command: "claude", name: "review", task: nil, split: split, float: float, cwd: cwd,
            outliveParent: outliveParent, machine: "air")
    }

    private func plan(
        _ options: PaneRunPlan.Options, beside target: ControlAddress.Pane? = nil, in panes: ServerPanes,
        workspaces: [LayoutDocument.Workspace]
    ) throws -> PaneRunPlan {
        try PaneRunPlan.make(options, target: target, in: panes, launch: .on(air), workspaces: workspaces)
    }

    private func failure(_ make: () throws -> PaneRunPlan) -> String? {
        do {
            _ = try make()
            return nil
        } catch {
            return (error as? ZenFailure)?.message
        }
    }

    func test_aRunOnAMachine_goesThere_asTheCallersChild_inANewTabOfTheWorkspaceHoldingItsFolder() throws {
        let home = workspace("/home/drew")
        let project = workspace("/home/drew/code")
        let run = try plan(
            options(cwd: "~/code/api"), in: panes([try caller()]), workspaces: [home, project, workspace("/srv")])

        XCTAssertEqual(run.request.on, "air")
        XCTAssertEqual(run.request.caller, "t1")
        XCTAssertEqual(run.request.cwd, "/home/drew/code/api")
        XCTAssertTrue(run.placed)
        XCTAssertEqual(run.request.labels[ServerLabel.place], "tab")
        XCTAssertEqual(run.request.labels[ServerLabel.workspace], project.key.uuidString)
        XCTAssertNotNil(run.request.labels[ServerLabel.tab].flatMap(UUID.init(uuidString:)))
        XCTAssertEqual(run.request.labels[ServerLabel.parent], "mac-core/t1")
        XCTAssertEqual(run.request.labels[ServerLabel.startedBy], "mac-core")
        XCTAssertEqual(run.request.labels[ServerLabel.name], "review")
        XCTAssertNil(run.request.labels[ServerLabel.pane], "a token here held a pane there from its adoption")
    }

    func test_aRunOnAMachine_answersAPaneToken_onlyOnceAnAppHerePlacesIt() throws {
        let run = try plan(options(), in: panes([try caller()]), workspaces: [workspace("/home/drew")])

        XCTAssertNil(run.token(placedAs: nil), "a token no pane holds named a terminal on another machine")
        XCTAssertEqual(run.token(placedAs: 31), 31)
    }

    func test_aRunOnAMachine_startsItsOwnShell_withNoneOfThisMacsVariables() throws {
        let run = try plan(options(cwd: "/srv"), in: panes([try caller()]), workspaces: [])

        XCTAssertEqual(run.request.argv.first, "/usr/bin/fish")
        for key in ["ZEN_SOCK", "ZEN_PANE", ControlEndpoint.environmentKey, "PATH"] {
            XCTAssertNil(run.request.environment[key], "\(key) went to another machine")
        }
    }

    func test_aRunOnAMachine_runsInTheShellItsConfigNames() throws {
        let fish = ServerMachine(
            id: "air-core", name: "air", state: "connected",
            facts: ServerMachineFacts(
                home: "/home/drew", shell: ["/usr/bin/bash"], integration: nil, configuredShell: ["/opt/bin/fish"]))
        let inFish = try PaneRunPlan.make(
            options(), target: nil, in: panes([try caller()]), launch: .on(fish), workspaces: [])
        XCTAssertEqual(inFish.request.argv.first, "/opt/bin/fish")
    }

    func test_aRunOnAMachineWhoseConfigNamesElvish_runsItsScriptInSh_withTheIntegrationThere() throws {
        let elvish = ServerMachine(
            id: "air-core", name: "air", state: "connected",
            facts: ServerMachineFacts(
                home: "/home/drew", shell: ["/usr/bin/bash"], integration: "/opt/zen",
                configuredShell: ["/usr/bin/elvish"]))
        let run = try PaneRunPlan.make(
            options(), target: nil, in: panes([try caller()]), launch: .on(elvish), workspaces: [])

        XCTAssertEqual(Array(run.request.argv.prefix(4)), ["/bin/sh", "-l", "-i", "-c"])
        XCTAssertTrue(run.request.argv.last?.contains("claude") == true)
        XCTAssertEqual(run.request.environment["GHOSTTY_RESOURCES_DIR"], "/opt/zen")
    }

    func test_aRunOnAMachineThatReportsNoShell_runsTheCommandInTheAccountsOwnLoginShell() throws {
        let old = ServerMachine(id: "old-core", name: "old", state: "connected")
        let run = try PaneRunPlan.make(
            options(), target: nil, in: panes([try caller()]), launch: .on(old), workspaces: [])

        XCTAssertEqual(Array(run.request.argv.prefix(2)), ["/bin/sh", "-c"])
        let script = try XCTUnwrap(run.request.argv.last)
        XCTAssertTrue(script.hasPrefix(#"case "${SHELL##*/}" in csh|tcsh) exec "$SHELL" "#), script)
        XCTAssertEqual(
            script.components(separatedBy: "claude").count - 1, 6,
            "the csh, fish and sh scripts title and run it: \(script)")
    }

    func test_aHelperOnAMachine_opensAsAFloatInItsParentsTab() throws {
        let run = try plan(options(float: nil), in: panes([try caller()]), workspaces: [workspace("/home/drew")])

        XCTAssertEqual(run.request.on, "air")
        XCTAssertEqual(run.placement, .float)
        XCTAssertTrue(run.placed)
        XCTAssertEqual(run.request.labels[ServerLabel.place], "float")
        XCTAssertEqual(run.request.labels[ServerLabel.tab], callerTab)
        XCTAssertEqual(run.request.labels[ServerLabel.workspace], callerWorkspace)
        XCTAssertEqual(run.request.labels[ServerLabel.parent], "mac-core/t1")
        XCTAssertEqual(run.request.labels[ServerLabel.name], "review")
    }

    func test_aHelperFromAnAgentInNoTab_opensATab_ratherThanRefusing() throws {
        let unshown = try ServerTerminal.fixture([
            "address": "t1", "cwd": "/Users/drew/code/app", "labels": ["zen.pane": "4"],
            "status": ["state": "working", "app": "claude"],
        ])

        let run = try plan(options(float: nil), in: panes([unshown]), workspaces: [workspace("/home/drew")])

        XCTAssertEqual(run.request.labels[ServerLabel.place], "tab")
    }

    func test_aRunOnAMachineThatOutlivesItsParent_orComesFromAPlainShell_opensATab() throws {
        let workspaces = [workspace("/home/drew")]

        let outliving = try plan(
            options(float: nil, outliveParent: true), in: panes([try caller()]), workspaces: workspaces)
        let fromShell = try plan(options(float: nil), in: panes([try caller(agent: false)]), workspaces: workspaces)

        XCTAssertEqual(outliving.request.labels[ServerLabel.place], "tab")
        XCTAssertEqual(fromShell.request.labels[ServerLabel.place], "tab")
    }

    func test_aTabOnAMachineWhereNoWorkspaceHoldsItsFolder_opensANewWorkspaceThere_neverAnotherProjects() throws {
        let run = try plan(options(cwd: "/tmp"), in: panes([try caller()]), workspaces: [workspace("/srv/one")])

        XCTAssertTrue(run.placed)
        XCTAssertEqual(run.request.cwd, "/tmp")
        XCTAssertEqual(run.request.labels[ServerLabel.place], "workspace")
        let key = try XCTUnwrap(run.request.labels[ServerLabel.workspace].flatMap(UUID.init(uuidString:)))
        XCTAssertNotEqual(key.uuidString, callerWorkspace)
        XCTAssertEqual(run.request.labels["zen.opened-from"], callerWorkspace)
        XCTAssertNotNil(run.request.labels[ServerLabel.tab].flatMap(UUID.init(uuidString:)))
    }

    func test_aRunOnAMachineWithNoFolderThere_runsUnshown() throws {
        let old = ServerMachine(id: "old-core", name: "old", state: "connected")
        let run = try PaneRunPlan.make(
            options(), target: nil, in: panes([try caller()]), launch: .on(old), workspaces: [])

        XCTAssertFalse(run.placed)
        for key in [ServerLabel.place, ServerLabel.tab, ServerLabel.workspace] {
            XCTAssertNil(run.request.labels[key], "\(key) asks an app to place a pane with no workspace")
        }
    }

    func test_withoutCwd_aRunStartsInTheCallersFolderWhenAWorkspaceThereHoldsIt_elseInThatMachinesHome() throws {
        let shared = workspace("/Users/drew/./code")

        let inProject = try plan(options(), in: panes([try caller()]), workspaces: [shared])
        let elsewhere = try plan(options(), in: panes([try caller(cwd: "/Users/drew/notes")]), workspaces: [shared])

        XCTAssertEqual(inProject.request.cwd, "/Users/drew/code/app")
        XCTAssertEqual(elsewhere.request.cwd, "/home/drew")
    }

    func test_aRunOnAMachine_refusesASplitOrAPaneHere_aFloatNoAgentStarted_andAFolderOnlyThisMacResolves() throws {
        let callers = panes([try caller()])

        XCTAssertNotNil(
            failure { try plan(options(float: true), in: panes([try caller(agent: false)]), workspaces: []) })
        XCTAssertNotNil(failure { try plan(options(split: .right), in: callers, workspaces: []) })
        XCTAssertNotNil(failure { try plan(options(), beside: .name("t1"), in: callers, workspaces: []) })
        XCTAssertEqual(
            failure { try plan(options(cwd: "code"), in: callers, workspaces: []) },
            "--cwd names a folder on air, so it starts with / or ~/. (bad_request)")
    }
}
