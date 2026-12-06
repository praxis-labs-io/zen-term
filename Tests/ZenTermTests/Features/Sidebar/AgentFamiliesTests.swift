import XCTest

@testable import ZenTerm

final class AgentFamiliesTests: XCTestCase {
    private func member(_ token: Int, parent: Int?, isAgent: Bool) -> AgentFamilies.Member {
        AgentFamilies.Member(
            item: SidebarAgentItem(
                id: SurfaceID(raw: token), state: .working, summary: "\(token)", detail: "", message: nil),
            since: nil, position: [token], token: token, parent: parent, isAgent: isAgent)
    }

    func test_eachRowSitsOneLevelUnderItsStarter_evenWhenAgentsNameEachOtherAsParent() {
        let members = [
            member(1, parent: 2, isAgent: true), member(2, parent: 1, isAgent: true),
            member(3, parent: 1, isAgent: false),
        ]

        let items = AgentFamilies.arrange(members, parents: [1: 2, 2: 1, 3: 1])

        XCTAssertEqual(items.map(\.id.raw), [1, 3, 2])
        XCTAssertEqual(items.map(\.level), [0, 1, 0])
    }

    func test_aRowTwoLevelsDown_namesItsStarterForVoiceOver_andOneLevelDownDoesNot() {
        let members = [
            member(1, parent: nil, isAgent: true), member(2, parent: 1, isAgent: true),
            member(3, parent: 2, isAgent: false), member(4, parent: 1, isAgent: false),
        ]

        let items = AgentFamilies.arrange(members, parents: [2: 1, 3: 2, 4: 1])

        XCTAssertEqual(items.map(\.id.raw), [1, 2, 3, 4])
        XCTAssertEqual(items.map(\.level), [0, 1, 2, 1])
        XCTAssertEqual(items.map(\.startedBy), [nil, nil, "2", nil])
    }

    private func item(_ raw: Int, _ place: String, order: Int, role: SidebarAgentItem.Role = .agent) -> SidebarAgentItem
    {
        var item = SidebarAgentItem(id: SurfaceID(raw: raw), state: .idle, summary: "\(raw)", detail: "", message: nil)
        item.place = SidebarAgentItem.Place(name: place, order: order)
        item.role = role
        return item
    }

    func test_groups_keepTheSidebarsOrder_whateverFamilyLeadsTheList() {
        let urgentInBeta = item(1, "Beta", order: 2)
        let alpha = item(2, "Alpha", order: 1)
        let laterBeta = item(3, "Beta", order: 2)

        let groups = AgentFamilies.grouped([[urgentInBeta], [alpha], [laterBeta]])

        XCTAssertEqual(groups.map(\.place.name), ["Alpha", "Beta"])
        XCTAssertEqual(groups.map { $0.items.map(\.id.raw) }, [[2], [1, 3]])
    }

    func test_families_splitAtEachTopLevelAgent_keepingTheirNestedRows() {
        let items = [item(1, "A", order: 1), item(2, "A", order: 1, role: .helper), item(3, "A", order: 1)]

        XCTAssertEqual(AgentFamilies.families(of: items).map { $0.map(\.id.raw) }, [[1, 2], [3]])
    }
}
