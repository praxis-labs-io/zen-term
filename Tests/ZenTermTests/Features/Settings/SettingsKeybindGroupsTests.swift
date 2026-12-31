import XCTest
import ZenTermCore

@testable import ZenTerm

final class SettingsKeybindGroupsTests: XCTestCase {
    private var listed: Set<String> {
        Set(SettingsKeybindsSection.groups.flatMap(\.1).map { $0.token() })
    }

    func test_everyEditableActionHasARow() {
        let editable = Set(
            commandActions(floatIds: ToolFloatCatalog.all.map(\.id)).filter { $0.surfaces().settings }.map {
                $0.token()
            })

        XCTAssertEqual(
            editable.subtracting(listed), [],
            "these say they are editable and the Shortcuts card has no row for them, so they are "
                + "unrebindable and nothing on screen says why")
        XCTAssertEqual(
            listed.subtracting(editable), [],
            "these have a row and the core says Settings does not list them")
    }

    func test_everyRowHasATitle() {
        for action in SettingsKeybindsSection.groups.flatMap(\.1) {
            XCTAssertFalse(CommandCatalog.spec(for: action).title.isEmpty, action.token())
        }
    }

    func test_noActionAppearsInTwoGroups() {
        let all = SettingsKeybindsSection.groups.flatMap(\.1).map { $0.token() }
        XCTAssertEqual(all.count, Set(all).count, "an action is listed in more than one group")
    }
}
