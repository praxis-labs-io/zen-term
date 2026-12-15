import Foundation
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct MachineWorkspacesTests {
    @Test func anOpeningIsRefused_onceItsMachineLeftTheConnectedState_orANewerAppWroteItsLayout() {
        let connected = [TerminalKit.Machine(id: "id-air", name: "air", state: .connected)]
        let dropped = [TerminalKit.Machine(id: "id-air", name: "air", state: .unreachable)]
        let gone = "id-gone-\(UUID().uuidString)"
        MachineNames.remember("pro", for: gone)

        #expect(MachineWorkspaces.refusal(on: "id-air", among: connected, newerLayout: []) == nil)
        #expect(
            MachineWorkspaces.refusal(on: "id-air", among: dropped, newerLayout: [])?.message == "air isn't connected.")
        #expect(
            MachineWorkspaces.refusal(on: gone, among: connected, newerLayout: [])?.message == "pro isn't connected.")
        #expect(
            MachineWorkspaces.refusal(on: "id-air", among: connected, newerLayout: ["id-air"])?.message
                == "Update ZenTerm to open workspaces on air.")
    }

    @Test func anOpeningOnAMachineRenamedWhileItsHomeWasAsked_isNotRefused() {
        let renamed = [TerminalKit.Machine(id: "id-air", name: "laptop", state: .connected)]

        #expect(MachineWorkspaces.refusal(on: "id-air", among: renamed, newerLayout: []) == nil)
    }

    @Test func aWorkspaceOnThisMac_opensAtTheHomeFolder_andIsNeverRefused() {
        var opened: URL?
        MachineWorkspaces.folder(of: nil, on: nil, among: []) { opened = $0 }

        #expect(opened == ShellLaunch.defaultCWD)
        #expect(MachineWorkspaces.refusal(on: nil, among: [], newerLayout: []) == nil)
    }
}
