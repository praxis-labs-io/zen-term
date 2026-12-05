import AppKit
import XCTest

@testable import ZenTerm

@MainActor
final class SidebarRowAgentStateTests: XCTestCase {
    func test_loudest_isBlockedOverDoneOverWorking_andIdleIsNone() {
        XCTAssertEqual(AttentionTone(loudestOf: [.working, .done, .blocked, .idle]), .blocked)
        XCTAssertEqual(AttentionTone(loudestOf: [.working, .done, .idle]), .done)
        XCTAssertEqual(AttentionTone(loudestOf: [.working, .idle]), .working)
        XCTAssertNil(AttentionTone(loudestOf: [.idle]))
        XCTAssertNil(AttentionTone(loudestOf: []))
    }

    private let alpha = WorkspaceID(raw: 1)
    private let beta = WorkspaceID(raw: 2)

    private func makeSidebar() -> SidebarView {
        let view = SidebarView(
            onSettings: {}, onActivate: { _ in }, onNewWorktree: { _ in }, onRenameWorkspace: { _ in },
            onCloseWorkspace: { _ in }, onAdd: {})
        view.render([
            item(.workspace(alpha), "Alpha"), item(.workspace(beta), "Beta"), item(.ghost("Gamma"), "Gamma"),
        ])
        return view
    }

    private func item(_ id: SidebarRowID, _ name: String) -> SidebarRowItem {
        SidebarRowItem(
            id: id, variant: .leading(.workspace), name: name, detail: nil, number: nil, isActive: false,
            makesWorktrees: false)
    }

    private func marks(_ view: SidebarView) -> [String: StateDot.State?] {
        Dictionary(
            uniqueKeysWithValues: view.rowsForTesting.map { row in
                (row.titleForTesting, (row.restingAccessory as? AgentStateGlyph).map(\.dot.state) ?? nil)
            })
    }

    func test_aWorkspaceRow_showsItsAgentsState_andNoOtherRowDoes() {
        let view = makeSidebar()

        view.markAgentStates([alpha: .blocked])

        XCTAssertEqual(marks(view), ["Alpha": .blocked, "Beta": nil, "Gamma": nil])
        XCTAssertEqual(view.rowsForTesting[0].accessibilityValue() as? String, "Waiting")
        XCTAssertNil(view.rowsForTesting[1].accessibilityValue())
    }

    func test_aWorkingWorkspace_spinsInsteadOfShowingADot() throws {
        let view = makeSidebar()

        view.markAgentStates([beta: .working])

        let glyph = try XCTUnwrap(view.rowsForTesting[1].restingAccessory as? AgentStateGlyph)
        XCTAssertNil(glyph.dot.state)
        XCTAssertTrue(glyph.isSpinning)
    }

    func test_aStateThatClears_takesItsMarkWithIt() {
        let view = makeSidebar()
        view.markAgentStates([alpha: .done])

        view.markAgentStates([:])

        XCTAssertNil(view.rowsForTesting[0].restingAccessory)
        XCTAssertNil(view.rowsForTesting[0].accessibilityValue())
    }

    func test_aRowBuiltAfterTheStatesLand_showsItsStateToo() {
        let view = makeSidebar()
        let delta = WorkspaceID(raw: 3)
        view.markAgentStates([delta: .done])

        view.render([item(.workspace(alpha), "Alpha"), item(.workspace(delta), "Delta")])

        XCTAssertEqual(marks(view), ["Alpha": nil, "Delta": .done])
    }
}
