import AppKit
import TerminalKit
import XCTest

@testable import ZenTerm

final class SidebarAgentRowTests: WindowTestCase {
    func test_aNewRow_buildsOnce() {
        XCTAssertEqual(SidebarAgentRow {}.buildsForTesting, 1)
    }

    func test_theShownRow_readsAsSelectedToAccessibility_andOnlyWhileShown() {
        let row = SidebarAgentRow {}
        row.render(
            SidebarAgentItem(id: SurfaceID(raw: 4), state: .idle, summary: "fix tests", detail: "", message: nil))
        XCTAssertFalse(row.isAccessibilitySelected())

        row.isShown = true
        XCTAssertTrue(row.isAccessibilitySelected())

        row.render(
            SidebarAgentItem(id: SurfaceID(raw: 4), state: .working, summary: "fix tests", detail: "", message: nil))
        XCTAssertTrue(row.isAccessibilitySelected(), "a re-render keeps the mark")

        row.isShown = false
        XCTAssertFalse(row.isAccessibilitySelected())
    }

    func test_aRobotChipAgent_isNamedToVoiceOver_thoughItsSecondLineIsTheWorkspace() {
        let row = SidebarAgentRow {}
        var item = SidebarAgentItem(
            id: SurfaceID(raw: 5), state: .working, summary: "Fix login", detail: "zen-term", message: nil)
        item.agentLabel = "aider"
        row.render(item)

        XCTAssertEqual(row.accessibilityValue() as? String, "aider, Working, zen-term")
    }

    func test_markingARowShown_keepsItsMessageInTheSpokenLabel() {
        let row = SidebarAgentRow {}
        row.render(
            SidebarAgentItem(
                id: SurfaceID(raw: 3), state: .blocked, summary: "fix tests", detail: "zen-term",
                message: "Waiting for approval"))

        row.isShown = true
        XCTAssertEqual(row.accessibilityLabel(), "fix tests, Waiting for approval")

        row.isShown = false
        XCTAssertEqual(row.accessibilityLabel(), "fix tests, Waiting for approval")
    }
}
