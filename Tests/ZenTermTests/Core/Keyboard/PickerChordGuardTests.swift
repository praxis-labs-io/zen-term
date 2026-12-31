import XCTest
import ZenTermCore

@testable import ZenTerm

final class PickerChordGuardTests: XCTestCase {
    private static let pickerOnly: [KeyAction] = [.command(.createWorktree), .command(.removeWorktree)]

    func test_pickerChords_reachTheTerminalWhenThePickerIsClosed() {
        for action in Self.pickerOnly {
            XCTAssertTrue(
                PickerChordGuard.shouldPassThrough(action: action, repoPickerIsOpen: false, sidebarHasFocus: false),
                action.token())
        }
    }

    func test_pickerChords_areOursWhileThePickerIsOpen() {
        for action in Self.pickerOnly {
            XCTAssertFalse(
                PickerChordGuard.shouldPassThrough(action: action, repoPickerIsOpen: true, sidebarHasFocus: false),
                action.token())
        }
    }

    func test_createWorktree_isOursWhileTheSidebarHasFocus_butRemoveWorktreeIsNot() {
        XCTAssertFalse(
            PickerChordGuard.shouldPassThrough(
                action: .command(.createWorktree), repoPickerIsOpen: false, sidebarHasFocus: true))
        XCTAssertTrue(
            PickerChordGuard.shouldPassThrough(
                action: .command(.removeWorktree), repoPickerIsOpen: false, sidebarHasFocus: true))
    }

    func test_everyOtherAction_isNeverPassedThrough() {
        for action in commandActions(floatIds: ToolFloatCatalog.all.map(\.id)) where !Self.pickerOnly.contains(action) {
            for pickerIsOpen in [true, false] {
                XCTAssertFalse(
                    PickerChordGuard.shouldPassThrough(
                        action: action, repoPickerIsOpen: pickerIsOpen, sidebarHasFocus: pickerIsOpen),
                    "\(action.token()) with the picker \(pickerIsOpen ? "open" : "closed")")
            }
        }
    }
}
