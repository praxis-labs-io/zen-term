import XCTest

@testable import ZenTerm

final class AgentFamiliesTests: XCTestCase {
    private func member(
        _ token: Int, parent: Int?, isAgent: Bool, state: AttentionTone = .working, since: Date? = nil
    ) -> AgentFamilies.Member {
        AgentFamilies.Member(
            item: SidebarAgentItem(
                id: SurfaceID(raw: token), state: state, summary: "\(token)", detail: "", message: nil),
            since: since, position: [token], token: token, parent: parent, isAgent: isAgent)
    }

    func test_aHelpersAskLiftsItsFamilyAboveFinishedTurns_andEachStateKeepsAgeOrder() {
        let old = Date(timeIntervalSince1970: 10)
        let recent = Date(timeIntervalSince1970: 20)
        let members = [
            member(1, parent: nil, isAgent: true, state: .done, since: recent),
            member(2, parent: nil, isAgent: true, state: .done, since: old),
            member(3, parent: nil, isAgent: true, state: .done, since: old),
            member(4, parent: 3, isAgent: true, state: .blocked, since: recent),
            member(5, parent: nil, isAgent: true, state: .blocked, since: old),
        ]

        let items = AgentFamilies.arrange(members, parents: [4: 3])

        XCTAssertEqual(items.map(\.id.raw), [5, 3, 4, 2, 1])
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
}
