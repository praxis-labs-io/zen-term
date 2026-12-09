import Testing
import ZenTermTestSupport

@testable import TerminalKit
@testable import ZenTerm

@Suite(.leakChecked)
struct MachineActionTests {
    private func offered(_ state: TerminalKit.Machine.State) -> MachineAction? {
        MachineAction.offered(for: TerminalKit.Machine(id: "c1", name: "air", state: state, build: "old"))
    }

    @Test func aMachineIsOfferedLogInWhileItNeedsOne_andUpdateWhileItsServerIsIncompatible() {
        #expect(offered(.needsLogin) == .logIn(machine: "air"))
        #expect(offered(.needsUpdate) == .update(machine: "air"))
        #expect(offered(.connected) == nil)
        #expect(offered(.connecting) == nil)
        #expect(offered(.unreachable) == nil)
    }

    @Test func eachActionNamesItsMachine_andRunsItsSetupJob() {
        #expect(MachineAction.logIn(machine: "air").title == "Log In to air")
        #expect(MachineAction.update(machine: "air").title == "Update air")
        #expect(MachineAction.logIn(machine: "air").label == "Log In")
        #expect(MachineAction.logIn(machine: "air").job == .logIn(machine: "air"))
        #expect(MachineAction.update(machine: "air").job == .update(machine: "air"))
    }
}
