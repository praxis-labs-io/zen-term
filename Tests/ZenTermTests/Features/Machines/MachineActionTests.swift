import Testing
import ZenTermTestSupport

@testable import TerminalKit
@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct MachineActionTests {
    private func offered(_ state: TerminalKit.Machine.State) -> MachineAction? {
        MachineAction.offered(for: TerminalKit.Machine(id: "c1", name: "air", state: state, build: "old"))
    }

    @Test func aMachineIsOfferedReconnectWhileUnreachable_logInWhileItNeedsOne_andUpdateWhileIncompatible() {
        #expect(offered(.unreachable) == .reconnect(machine: "air"))
        #expect(offered(.needsLogin) == .logIn(machine: "air"))
        #expect(offered(.needsUpdate) == .update(machine: "air"))
        #expect(offered(.connected) == nil)
        #expect(offered(.connecting) == nil)
    }

    @Test func eachActionNamesItsMachine_andRunsItsSetupJob_exceptReconnect() {
        #expect(MachineAction.reconnect(machine: "air").title == "Reconnect air")
        #expect(MachineAction.logIn(machine: "air").title == "Log In to air")
        #expect(MachineAction.update(machine: "air").title == "Update air")
        #expect(MachineAction.reconnect(machine: "air").job == nil)
        #expect(MachineAction.logIn(machine: "air").job == .logIn(machine: "air"))
        #expect(MachineAction.update(machine: "air").job == .update(machine: "air"))
    }

    @Test func eachActionsSidebarIcon_isItsSymbol_andItsTooltipIsTheActionAlone() {
        let looks = [MachineAction.reconnect(machine: "air"), .logIn(machine: "air"), .update(machine: "air")]
            .map { SidebarMachineSection.look(of: $0) }
        #expect(looks.map(\.symbol) == ["arrow.clockwise", "lock", "square.and.arrow.down"])
        #expect(looks.map(\.tooltip) == ["Reconnect", "Log in", "Update"])
    }
}
