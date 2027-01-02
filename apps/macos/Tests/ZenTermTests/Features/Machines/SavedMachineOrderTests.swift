import Foundation
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
@Suite(.leakChecked)
struct SavedMachineOrderTests {
    private func machine(_ id: String) -> TerminalKit.Machine {
        TerminalKit.Machine(id: id, name: id, state: .connected, target: id)
    }

    @Test func aMoveIsKept_andAMachineAddedLaterComesLast() throws {
        let order = SavedMachineOrder(defaults: try TemporaryDefaults.make())
        let listed = ["a", "b", "c"].map(machine)
        #expect(order.arranged(listed).map(\.id) == ["a", "b", "c"])

        #expect(order.move("c", by: -1, among: listed))
        #expect(order.move("c", by: -1, among: listed))

        #expect(order.arranged(listed).map(\.id) == ["c", "a", "b"])
        #expect(order.arranged([machine("new")] + listed).map(\.id) == ["c", "a", "b", "new"])
        #expect(order.arranged([machine("a"), machine("c")]).map(\.id) == ["c", "a"])
    }
}
