import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct MachineWorkspacesTests {
    @Test func anOpeningIsRefused_onceItsMachineLeftTheConnectedState_orANewerAppWroteItsLayout() {
        let connected = [TerminalKit.Machine(id: "1", name: "air", state: .connected)]
        let dropped = [TerminalKit.Machine(id: "1", name: "air", state: .unreachable)]

        #expect(MachineWorkspaces.refusal(on: "air", among: connected, newerLayout: []) == nil)
        #expect(
            MachineWorkspaces.refusal(on: "air", among: dropped, newerLayout: [])?.message == "air isn't connected.")
        #expect(MachineWorkspaces.refusal(on: "air", among: [], newerLayout: [])?.message == "air isn't connected.")
        #expect(
            MachineWorkspaces.refusal(on: "air", among: connected, newerLayout: ["air"])?.message
                == "Update ZenTerm to open workspaces on air.")
    }
}
