import Testing
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
@Suite(.leakChecked)
struct MachineAgentsTests {
    private func item(
        _ raw: Int, _ state: AttentionTone = .working, in workspace: String, order: Int, on machine: String? = nil,
        level: Int = 0, label: String? = nil
    ) -> SidebarAgentItem {
        var item = SidebarAgentItem(
            id: SurfaceID(raw: raw), state: state, summary: "\(raw)", detail: "\(workspace) detail", message: nil)
        item.place = SidebarAgentItem.Place(name: workspace, order: order, machine: machine)
        item.level = level
        item.role = level == 0 ? .agent : .helper
        item.agentLabel = label
        return item
    }

    @Test func onlyTheMachinesAgents_areListed_groupedByWorkspace_inSidebarOrder() {
        let items = [
            item(1, .blocked, in: "Server", order: 1),
            item(2, in: "Term", order: 0),
            item(3, in: "Notes", order: 0, on: "air"),
            item(4, in: "Server", order: 1),
        ]
        let groups = MachineAgents.groups(items, on: nil)
        #expect(groups.map(\.place.name) == ["Term", "Server"])
        #expect(groups[1].items.map(\.id.raw) == [1, 4])
        #expect(MachineAgents.groups(items, on: "air").map(\.place.name) == ["Notes"])
    }

    @Test func aHelper_staysUnderItsAgent_andAnAgentRowDropsItsWorkspace() {
        let items = [
            item(1, in: "Term", order: 0, label: "codex"),
            item(2, in: "Elsewhere", order: 3, level: 1),
        ]
        let group = MachineAgents.groups(items, on: nil)
        #expect(group.count == 1)
        #expect(group[0].items.map(\.id.raw) == [1, 2])
        #expect(group[0].items[0].detail == "codex")
    }

    @Test func everyMachine_listsInTileOrder_underHeadingsThatNameTheMachine() {
        let items = [
            item(1, .blocked, in: "Notes", order: 0, on: "air"),
            item(2, in: "Server", order: 1),
            item(3, in: "Term", order: 0),
        ]
        let groups = MachineAgents.groupsOnEveryMachine(items, machines: [(nil, "pro"), ("air", "omakase-air")])
        #expect(groups.map(\.heading) == ["Term · pro", "Server · pro", "Notes · omakase-air"])
        #expect(MachineAgents.groups(items, on: nil).map(\.heading) == ["Term", "Server"])
    }

    @Test func aMachinesBadge_isWaitingOverDone_andNoneWhileOnlyWorking() {
        let items = [
            item(1, .done, in: "A", order: 0, on: "air"),
            item(2, .blocked, in: "B", order: 1, on: "air"),
            item(3, .done, in: "C", order: 0),
            item(4, .working, in: "D", order: 0, on: "box"),
        ]
        let badges = MachineAgents.badges(items)
        #expect(badges["air"] == .blocked)
        #expect(badges[nil as String?] == .done)
        #expect(badges["box"] == nil)
    }
}
