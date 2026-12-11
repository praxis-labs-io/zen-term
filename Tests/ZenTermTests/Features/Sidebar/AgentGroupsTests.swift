import Testing
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
@Suite(.leakChecked)
struct AgentGroupsTests {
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

    @Test func agents_groupByWorkspace_machinesThenWorkspacesInSidebarOrder() {
        let items = [
            item(1, .blocked, in: "Notes", order: 0, on: "air"),
            item(2, .blocked, in: "Server", order: 1),
            item(3, in: "Term", order: 0),
            item(4, in: "Server", order: 1),
        ]
        let groups = AgentGroups.make(items, machines: [(nil, "pro"), ("air", "omakase-air")])
        #expect(groups.map(\.place.name) == ["Term", "Server", "Notes"])
        #expect(groups.map(\.machine) == ["pro", "pro", "omakase-air"])
        #expect(groups[1].items.map(\.id.raw) == [2, 4])
    }

    @Test func oneMachine_namesNoMachine() {
        let groups = AgentGroups.make([item(1, in: "Term", order: 0)], machines: [(nil, "pro")])
        #expect(groups.map(\.machine) == [nil])
    }

    @Test func aHelper_staysUnderItsAgent_andAnAgentRowDropsItsWorkspace() {
        let items = [
            item(1, in: "Term", order: 0, label: "codex"),
            item(2, in: "Elsewhere", order: 3, level: 1),
        ]
        let group = AgentGroups.make(items, machines: [])
        #expect(group.count == 1)
        #expect(group[0].items.map(\.id.raw) == [1, 2])
        #expect(group[0].items[0].detail == "codex")
    }
}
