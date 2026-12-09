import Foundation
import Testing
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

@Suite(.leakChecked)
@MainActor
struct MachineRenamesTests {
    private func machine(_ id: String, _ name: String) -> Machine { Machine(id: id, name: name, state: .connected) }

    @Test func aRenamedMachinesAddressesTakeItsNewName_andOthersKeepTheirs() {
        let renames = MachineRenames(
            from: [machine("1", "air"), machine("2", "pro")], to: [machine("1", "laptop"), machine("2", "pro")])

        #expect(renames.renamed("air/t7") == "laptop/t7")
        #expect(renames.renamed("pro/t7") == nil)
        #expect(renames.renamed("t7") == nil)
        #expect(renames.renamingKeys(["air/t1": 1, "t2": 2]) == ["laptop/t1": 1, "t2": 2])
    }

    @Test func twoMachinesSwappingNames_eachTakeTheOthers() {
        let renames = MachineRenames(
            from: [machine("1", "air"), machine("2", "pro")], to: [machine("1", "pro"), machine("2", "air")])

        #expect(renames.renamingKeys(["air/t1": 1, "pro/t1": 2]) == ["pro/t1": 1, "air/t1": 2])
    }

    @Test func aMachineAddedOrRemoved_isNoRename() {
        #expect(MachineRenames(from: [machine("1", "air")], to: [machine("2", "air")]).isEmpty)
        #expect(MachineRenames(from: [], to: [machine("1", "air")]).isEmpty)
    }

    @Test func theServerReportsAddressesChangedWhenAMachineIsRenamed_andNotForAStateChange() {
        let server = TerminalServer(executable: URL(fileURLWithPath: "/usr/bin/false"), session: nil)
        var reports = 0
        server.onAddressesChanged = { reports += 1 }
        server.machinesChanged([ServerMachine(id: "1", name: "air", state: "connected")], at: 0)
        server.machinesChanged([ServerMachine(id: "1", name: "air", state: "unreachable")], at: 0)
        #expect(reports == 0)

        server.machinesChanged([ServerMachine(id: "1", name: "laptop", state: "unreachable")], at: 0)
        #expect(reports == 1)
    }
}
