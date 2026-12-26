import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct MachineMenuTests {
    private func head(_ state: TerminalKit.Machine.State?, addsWorkspace: Bool = false) -> SidebarSectionItem {
        SidebarSectionItem(
            machine: "id-air", title: "air", foldKey: "id-air", isFolded: false, state: state,
            addsWorkspace: addsWorkspace, notice: nil,
            action: state.flatMap { MachineAction.offered(for: Machine(id: "id-air", name: "air", state: $0)) },
            rows: [])
    }

    private func titles(_ head: SidebarSectionItem, listsThisMac: Bool = true) -> [[String]] {
        MachineMenu(head, listsThisMac: listsThisMac) { _ in }.items.map { $0.map(\.title) }
    }

    @Test func anotherMachine_offersWhatItsStateNeeds_orAWorkspaceOnceConnected() {
        #expect(titles(head(.connected, addsWorkspace: true)) == [["New Workspace"], ["Edit Machine…"]])
        #expect(titles(head(.unreachable)) == [["Reconnect"], ["Edit Machine…"]])
        #expect(titles(head(.needsLogin)) == [["Log In"], ["Edit Machine…"]])
        #expect(titles(head(.needsUpdate)) == [["Update"], ["Edit Machine…"]])
        #expect(titles(head(.connecting)) == [["Edit Machine…"]])
        #expect(titles(head(nil)).isEmpty, "Settings has no row for a machine the server has not listed")
    }

    @Test func thisMac_isEditedOnlyWhereSettingsListsIt() {
        let thisMac = SidebarSectionItem(
            machine: nil, title: "pro", foldKey: SidebarFolds.thisMac, isFolded: false, state: nil,
            addsWorkspace: true, notice: nil, action: nil, rows: [])

        #expect(titles(thisMac) == [["New Workspace"], ["Edit Machine…"]])
        #expect(titles(thisMac, listsThisMac: false) == [["New Workspace"]])
    }
}
