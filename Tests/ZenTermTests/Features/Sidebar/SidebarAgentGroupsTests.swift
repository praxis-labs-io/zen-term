import AppKit
import XCTest

@testable import ZenTerm

@MainActor
final class SidebarAgentGroupsTests: XCTestCase {
    private func makeSidebar() -> SidebarView {
        SidebarView(
            onSettings: {}, onActivate: { _ in }, onNewWorktree: { _ in }, onRenameWorkspace: { _ in },
            onCloseWorkspace: { _ in }, onAdd: {})
    }

    private func agent(_ raw: Int, in place: String, order: Int, label: String? = nil) -> SidebarAgentItem {
        var item = SidebarAgentItem(
            id: SurfaceID(raw: raw), state: .idle, summary: "agent \(raw)", detail: place, message: nil)
        item.place = SidebarAgentItem.Place(name: place, order: order)
        item.agentLabel = label
        return item
    }

    private func section(_ view: SidebarView) -> [String] {
        view.agentSectionForTesting.map { child in
            if let header = child as? PaletteSectionHeader { return "# \(header.title)" }
            return (child as? SidebarAgentRow)?.summaryTextForTesting ?? "?"
        }
    }

    func test_agentsFromOnePlace_showNoLabel() {
        let view = makeSidebar()

        view.renderAgents([agent(1, in: "Zen Term", order: 0), agent(2, in: "Zen Term", order: 0)])

        XCTAssertEqual(section(view), ["agent 1", "agent 2"])
    }

    func test_agentsFromTwoPlaces_groupUnderALabelEach_inSidebarOrder() {
        let view = makeSidebar()

        view.renderAgents([
            agent(1, in: "zen-review", order: 2), agent(2, in: "Zen Term", order: 0),
            agent(3, in: "zen-review", order: 2),
        ])

        XCTAssertEqual(section(view), ["# Zen Term", "agent 2", "# zen-review", "agent 1", "agent 3"])
    }

    func test_aPlaceWhoseAgentsLeave_takesItsLabelWithIt() {
        let view = makeSidebar()
        view.renderAgents([agent(1, in: "zen-review", order: 2), agent(2, in: "Zen Term", order: 0)])

        view.renderAgents([agent(2, in: "Zen Term", order: 0)])

        XCTAssertEqual(section(view), ["agent 2"])
    }

    func test_anAgentRow_isOneLine_withItsWorkspaceLeftToTheLabel() throws {
        let view = makeSidebar()

        view.renderAgents([agent(1, in: "Zen Term", order: 0, label: "codex")])

        let row = try XCTUnwrap(view.agentRowsForTesting.first)
        XCTAssertNil(row.content.subtitle)
        XCTAssertEqual(row.content.titleSuffix, "codex")
        XCTAssertEqual(row.accessibilityValue() as? String, "Idle, Zen Term", "a screen reader still hears the place")
    }
}
