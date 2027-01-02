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

    @Test func prioritized_placesEachFamilyByItsMostUrgentMember_andNamesItsMachine() {
        let items = [
            item(1, .idle, in: "Term", order: 0),
            item(2, .working, in: "Term", order: 0, level: 1),
            item(3, .working, in: "Notes", order: 0, on: "air"),
            item(4, .idle, in: "Photos", order: 1, on: "air"),
            item(5, .blocked, in: "Photos", order: 1, on: "air", level: 1),
        ]
        let listed = AgentGroups.prioritized(items, machines: [(nil, "pro"), ("air", "omakase-air")])
        #expect(listed.map(\.id.raw) == [4, 5, 1, 2, 3])
        #expect(
            listed.map(\.detail) == [
                "Photos · omakase-air", "Photos detail", "Term · pro", "Term detail", "Notes · omakase-air",
            ])
    }

    @Test func oneMachine_takesNoHeading() {
        let groups = AgentGroups.make([item(1, in: "Term", order: 0)], machines: [(nil, "pro")])
        #expect(groups.map(\.heading) == [nil])
    }

    @Test func aReconnectWhileTheSidebarIsInUse_keepsAllMachines_andNeverDropsAPickedMachineShowing() {
        let heads = [nil, "id-air"].map {
            SidebarSectionItem(
                machine: $0, title: "", foldKey: nil, isFolded: false, state: $0 == nil ? nil : .connected,
                addsWorkspace: true, notice: nil, action: nil, rows: [])
        }
        let picked = SidebarMachineScope.machine("id-air")

        #expect(picked.shown(after: .all, in: heads, isSidebarInUse: true) == .all)
        #expect(picked.shown(after: .all, in: heads, isSidebarInUse: false) == picked)
        #expect(picked.shown(after: picked, in: heads, isSidebarInUse: true) == picked)
    }

    @Test func machineViewsKeepRemoteHelpersWithTheirStarter() {
        let items = [
            item(1, in: "Term", order: 0),
            item(2, in: "Elsewhere", order: 3, on: "air", level: 1),
            item(3, in: "Notes", order: 1, on: "air"),
        ]
        #expect(SidebarMachineScope.machine(nil).agents(in: items).map(\.id.raw) == [1, 2])
        #expect(SidebarMachineScope.machine("air").agents(in: items).map(\.id.raw) == [3])
        #expect(SidebarMachineScope.all.agents(in: items) == items)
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

    @Test func hidingStates_keepsTheOthers_andAHelperWhoseAgentHidesStandsAlone() {
        let items = [
            item(1, in: "Term", order: 0),
            item(2, .blocked, in: "Term", order: 0, level: 1),
            item(3, .idle, in: "Server", order: 1),
            item(4, .done, in: "Notes", order: 0, on: "air"),
        ]
        let shown = AgentGroups.filtered(items, states: [.blocked, .done, .idle], processes: true)
        #expect(shown.map(\.id.raw) == [2, 3, 4])
        #expect(shown.map(\.level) == [0, 0, 0])
        #expect(shown.map(\.role) == [.agent, .agent, .agent])
    }

    @Test func aHelperWhoseStarterHides_movesUnderTheNearestShownStarter() {
        var deep = item(3, .done, in: "Term", order: 0, level: 2)
        deep.startedBy = "2"
        let items = [item(1, .blocked, in: "Term", order: 0), item(2, in: "Term", order: 0, level: 1), deep]
        let shown = AgentGroups.filtered(items, states: [.blocked, .done], processes: true)
        #expect(shown.map(\.id.raw) == [1, 3])
        #expect(shown.map(\.level) == [0, 1])
        #expect(shown.map(\.role) == [.agent, .helper])
        #expect(shown[1].startedBy == nil, "its indent already shows its starter")
    }

    @Test func aProcess_showsUnderAShownStarter_andHidesWithAHiddenOne() {
        var process = item(2, in: "Term", order: 0, level: 1)
        process.role = .process
        var other = item(4, in: "Server", order: 1, level: 1)
        other.role = .process
        let items = [item(1, .blocked, in: "Term", order: 0), process, item(3, in: "Server", order: 1), other]
        let all = Set(AttentionTone.allCases)
        #expect(AgentGroups.filtered(items, states: [.blocked], processes: true).map(\.id.raw) == [1, 2])
        #expect(AgentGroups.filtered(items, states: all, processes: false).map(\.id.raw) == [1, 3])
        let kept = AgentGroups.filtered(items, states: all, processes: true)
        #expect(kept.map(\.role) == [.agent, .process, .agent, .process])
    }
}
