import Foundation
import ServerKit
import TabKit
import TerminalKit
import Testing
import WorktreeKit
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct ShellMachineTests {
    private let facts = MachineFacts(home: "/home/deploy", shell: ["/usr/bin/zsh"], integration: nil)

    @Test func aNewPaneInAWorkspaceOnARenamedMachine_runsOnItsID_withTheFactsListedForIt() {
        let workspace = WorkspaceController(
            id: WorkspaceID(raw: 1), isConfigured: false, name: nil, folder: URL(fileURLWithPath: "/home/deploy"),
            firstTab: TabID(1), machineID: "id-air")
        let renamed = [TerminalKit.Machine(id: "id-air", name: "laptop", state: .connected, facts: facts)]

        let shell = ShellLaunch.shell(cwd: nil, on: .on(workspace.machineID, among: renamed))

        #expect(shell.machine == "id-air")
        #expect(shell.workingDirectory?.path == "/home/deploy")
        #expect(shell.command == "/usr/bin/zsh")
    }

    @Test func aMachineThisAppHasNotListed_runsByItsID_whichItsServerTakesToo() {
        #expect(ShellMachine.on("id-air", among: []).name == "id-air")
    }

    @Test func noMachine_isThisMac() {
        #expect(ShellMachine.on(nil, among: []) == .thisMac)
    }

    @Test func aHelperFloatInAnotherMachinesTab_runsAsItsTerminalsMachine_andOneOnTheTabsOwnMachineKeepsTheTabs() {
        let machines = [TerminalKit.Machine(id: "id-air", name: "air", state: .connected, facts: facts)]

        #expect(ShellMachine.ofFloat(at: "air/t17", inTabOn: nil, among: machines)?.name == "air")
        #expect(ShellMachine.ofFloat(at: "t17", inTabOn: "id-air", among: machines) == .thisMac)
        #expect(ShellMachine.ofFloat(at: "air/t17", inTabOn: "id-air", among: machines) == nil)
        #expect(ShellMachine.ofFloat(at: "t17", inTabOn: nil, among: machines) == nil)
    }
}
