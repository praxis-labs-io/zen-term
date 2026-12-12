import AppKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct SettingsMachinesSectionTests {
    private final class Listed {
        var machines: [TerminalKit.Machine]
        init(_ machines: [TerminalKit.Machine]) { self.machines = machines }
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func rows(in view: NSView) -> [MachineRow] {
        descendants(of: view).compactMap { $0 as? MachineRow }
    }

    private func texts(in view: NSView) -> [String] {
        descendants(of: view).compactMap { ($0 as? NSTextField)?.stringValue }
    }

    private let air = TerminalKit.Machine(id: "c1", name: "air", state: .connected, target: "drew@air.local")
    private let box = TerminalKit.Machine(id: "c2", name: "box", state: .unreachable, target: "box")

    @Test func eachMachine_isARow_withItsNameTargetAndStateWord() {
        let section = SettingsMachinesSection { [air, box] }
        let detail = section.makeDetailView()
        let rows = rows(in: detail)

        #expect(rows.map(\.machineID) == ["c1", "c2"])
        #expect(rows.map(\.renderedStateForTesting.word) == ["Connected", "Not Connected"])
        #expect(texts(in: rows[0]).contains("air"))
        #expect(texts(in: rows[0]).contains("drew@air.local"))
        #expect(rows[0].accessibilityLabel() == "Edit air")
        #expect(rows[0].accessibilityValue() as? String == "Connected")
    }

    @Test func everyState_readsAsItsTitleCaseWord() {
        let words = [TerminalKit.Machine.State.connected, .connecting, .needsLogin, .needsUpdate, .unreachable].map(
            \.word)

        #expect(words == ["Connected", "Connecting", "Needs Login", "Needs Update", "Not Connected"])
    }

    @Test func noMachines_showsTheEmptyState() {
        let detail = SettingsMachinesSection { [] }.makeDetailView()

        #expect(rows(in: detail).isEmpty)
        #expect(
            texts(in: detail).contains(
                "No machines yet. Add one to open workspaces and run panes on it from this Mac."))
    }

    @Test func aStateChange_updatesTheRowInPlace_andARenameRebuildsIt() throws {
        let listed = Listed([air, box])
        let section = SettingsMachinesSection { listed.machines }
        let detail = section.makeDetailView()
        let first = try #require(rows(in: detail).first)

        listed.machines[0] = TerminalKit.Machine(id: "c1", name: "air", state: .needsLogin, target: "drew@air.local")
        section.machinesChanged()

        #expect(rows(in: detail).first === first)
        #expect(first.renderedStateForTesting.word == "Needs Login")

        listed.machines[0] = TerminalKit.Machine(id: "c1", name: "laptop", state: .connected, target: "drew@air.local")
        section.machinesChanged()

        #expect(rows(in: detail).first !== first)
        #expect(texts(in: try #require(rows(in: detail).first)).contains("laptop"))
    }

    @Test func choosingARow_editsThatMachine_asTheServerListsItNow() throws {
        let section = SettingsMachinesSection { [air, box] }
        var edited: [TerminalKit.Machine] = []
        section.onEditMachine = { edited.append($0) }
        let detail = section.makeDetailView()

        try #require(rows(in: detail).last).onChoose()

        #expect(edited == [box])
    }

    @Test func theStopsAreTheRows_thenTheAddButton() throws {
        let section = SettingsMachinesSection { [air, box] }
        let detail = section.makeDetailView()
        let add = try #require(descendants(of: detail).compactMap { $0 as? AppButton }.first)

        #expect(add.title == "＋ Add Machine")
        #expect(
            section.detailStops().map(ObjectIdentifier.init)
                == (rows(in: detail) + [add]).map(ObjectIdentifier.init))
    }
}
