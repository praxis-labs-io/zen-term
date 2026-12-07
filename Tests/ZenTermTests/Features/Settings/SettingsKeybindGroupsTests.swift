import XCTest

@testable import ZenTerm

final class SettingsKeybindGroupsTests: XCTestCase {
    private var listed: Set<String> {
        Set(SettingsKeybindsSection.groups.flatMap(\.1).map(\.actionToken))
    }

    func test_everyEditableActionHasARow() {
        let editable = Set(
            KeyInterceptor.ReservedChord.everyAction.filter(\.isEditableInSettings).map(\.actionToken))

        XCTAssertEqual(
            editable.subtracting(listed), [],
            "these say they are editable and the Shortcuts card has no row for them, so they are "
                + "unrebindable and nothing on screen says why")
        XCTAssertEqual(
            listed.subtracting(editable), [],
            "these have a row that isEditableInSettings says should not exist")
    }

    func test_everyRowHasATitle() {
        for action in SettingsKeybindsSection.groups.flatMap(\.1) {
            XCTAssertFalse(CommandCatalog.spec(for: action).title.isEmpty, action.actionToken)
        }
    }

    func test_noActionAppearsInTwoGroups() {
        let all = SettingsKeybindsSection.groups.flatMap(\.1).map(\.actionToken)
        XCTAssertEqual(all.count, Set(all).count, "an action is listed in more than one group")
    }
}
