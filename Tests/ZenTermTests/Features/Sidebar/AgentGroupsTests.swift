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

    @Test func agents_groupByMachineInSidebarOrder_keepingTheirUrgencyOrder() {
        let items = [
            item(1, .blocked, in: "Notes", order: 0, on: "air"),
            item(2, .blocked, in: "Server", order: 1),
            item(3, in: "Term", order: 0),
            item(4, in: "Photos", order: 1, on: "air"),
        ]
        let groups = AgentGroups.make(items, machines: [(nil, "pro"), ("air", "omakase-air")])
        #expect(groups.map(\.heading) == ["pro", "omakase-air"])
        #expect(groups.map { $0.items.map(\.id.raw) } == [[2, 3], [1, 4]])
        #expect(groups[0].items[0].detail == "Server detail")
    }

    @Test func oneMachine_takesNoHeading() {
        let groups = AgentGroups.make([item(1, in: "Term", order: 0)], machines: [(nil, "pro")])
        #expect(groups.map(\.heading) == [nil])
    }

    @Test func aHelper_staysUnderItsAgent_whereverItRuns() {
        let items = [
            item(1, in: "Term", order: 0),
            item(2, in: "Elsewhere", order: 3, on: "air", level: 1),
        ]
        let groups = AgentGroups.make(items, machines: [(nil, "pro"), ("air", "omakase-air")])
        #expect(groups.count == 1)
        #expect(groups[0].items.map(\.id.raw) == [1, 2])
    }

    @Test func quietMode_keepsOnlyWaitingRows_andAWaitingHelperStandsAlone() {
        let items = [
            item(1, in: "Term", order: 0),
            item(2, .blocked, in: "Term", order: 0, level: 1),
            item(3, in: "Server", order: 1),
            item(4, .done, in: "Notes", order: 0, on: "air"),
        ]
        let waiting = AgentGroups.waiting(items)
        #expect(waiting.map(\.id.raw) == [2, 4])
        #expect(waiting.map(\.level) == [0, 0])
        #expect(waiting.map(\.role) == [.agent, .agent])
    }
}
