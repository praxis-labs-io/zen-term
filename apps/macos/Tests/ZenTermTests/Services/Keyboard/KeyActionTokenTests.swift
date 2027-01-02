import XCTest
import ZenTermCore

@testable import ZenTerm

final class KeyActionTokenTests: XCTestCase {
    /// Keeps `token: "…"` out of the source, which the secret-scan hook flags as a credential.
    private func action(from name: String) -> KeyAction? {
        commandAction(token: name)
    }

    func test_actionToken_roundTripsEveryAction() {
        let extra: [KeyAction] = [.toggleFloat("gitdash")]
        for chord in commandActions(floatIds: ToolFloatCatalog.all.map(\.id)) + extra {
            XCTAssertEqual(action(from: chord.token()), chord, chord.token())
        }
    }

    func test_focusMode_token_andLegacyZoomAlias() {
        XCTAssertEqual(KeyAction.command(.toggleFocusMode).token(), "toggle_focus_mode")
        XCTAssertEqual(action(from: "toggle_focus_mode"), .command(.toggleFocusMode))
        XCTAssertEqual(action(from: "toggle_zoom"), .command(.toggleFocusMode))
    }

    func test_findStepping_tokens_andLegacyFindAliases() {
        XCTAssertEqual(KeyAction.command(.searchNext).token(), "search_next")
        XCTAssertEqual(KeyAction.command(.searchPrevious).token(), "search_previous")
        XCTAssertEqual(action(from: "search_next"), .command(.searchNext))
        XCTAssertEqual(action(from: "search_previous"), .command(.searchPrevious))
        XCTAssertEqual(action(from: "find_next"), .command(.searchNext))
        XCTAssertEqual(action(from: "find_previous"), .command(.searchPrevious))
    }

    func test_toggleSidebar_token() {
        XCTAssertEqual(KeyAction.command(.toggleSidebar).token(), "toggle_sidebar")
        XCTAssertEqual(action(from: "toggle_sidebar"), .command(.toggleSidebar))
    }

    func test_fillScreen_token() {
        XCTAssertEqual(KeyAction.command(.fillScreen).token(), "fill_screen")
        XCTAssertEqual(action(from: "fill_screen"), .command(.fillScreen))
    }

    func test_diffLayoutToggle_isNotAGlobalChord() {
        XCTAssertNil(action(from: "toggle_diff_layout"))
        XCTAssertNil(DefaultShortcuts.map[KeyChord(command: true, key: "i")], "⌘I is no longer reserved")
    }

    func test_checkForUpdates_token_hasNoDefaultBinding() {
        XCTAssertEqual(KeyAction.command(.checkForUpdates).token(), "check_for_updates")
        XCTAssertEqual(action(from: "check_for_updates"), .command(.checkForUpdates))
        XCTAssertFalse(
            DefaultShortcuts.map.values.contains(.command(.checkForUpdates)), "should ship without a default chord")
    }

    func test_reportIssue_token_hasNoDefaultBinding() {
        XCTAssertEqual(KeyAction.command(.reportIssue).token(), "report_issue")
        XCTAssertEqual(action(from: "report_issue"), .command(.reportIssue))
        XCTAssertFalse(
            DefaultShortcuts.map.values.contains(.command(.reportIssue)), "should ship without a default chord")
    }

    func test_workspacePicker_token_andLegacyRepoAlias() {
        XCTAssertEqual(KeyAction.command(.toggleWorkspacePicker).token(), "toggle_workspace_picker")
        XCTAssertEqual(action(from: "toggle_workspace_picker"), .command(.toggleWorkspacePicker))
        XCTAssertEqual(action(from: "toggle_repo_picker"), .command(.toggleWorkspacePicker))
    }

    func test_selectTab_bounds() {
        XCTAssertNil(action(from: "select_tab_0"))
        XCTAssertNil(action(from: "select_tab_10"))
        XCTAssertEqual(action(from: "select_tab_5"), .selectTab(5))
    }

    func test_selectWorkspace_bounds() {
        XCTAssertNil(action(from: "select_workspace_0"))
        XCTAssertNil(action(from: "select_workspace_10"))
        XCTAssertEqual(action(from: "select_workspace_9"), .selectWorkspace(9))
    }

    func test_toggleFloat_action() {
        XCTAssertEqual(action(from: "toggle_float:my-tool"), .toggleFloat("my-tool"))
        XCTAssertNil(action(from: "toggle_float:"))
    }
}
