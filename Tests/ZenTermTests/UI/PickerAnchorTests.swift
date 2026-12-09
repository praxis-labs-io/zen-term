import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct PickerAnchorTests {
    private static func checkboxes() -> CheckboxDropdown {
        let items = ["One", "Two", "Three"].map { CheckboxDropdownItem(title: $0, isChecked: true) }
        return CheckboxDropdown(title: "All shown", items: items, onToggle: { _ in })
    }

    @Test(arguments: [false, true])
    func takingFirstResponder_turnsOnKeyboardFocus(iconPicker: Bool) {
        let anchor: PickerAnchor = iconPicker ? IconPickerField(selected: "hammer") : Self.checkboxes()

        #expect(anchor.becomeFirstResponder())
        #expect(anchor.hasKeyboardFocus)

        #expect(anchor.resignFirstResponder())
        #expect(!anchor.hasKeyboardFocus)
    }

    private final class KeyRecorder: NSView {
        var keys: [UInt16] = []
        override func keyDown(with event: NSEvent) { keys.append(event.keyCode) }
    }

    @Test(arguments: [false, true])
    func aClosedTabWithNoHandler_goesOnToTheNextResponder(iconPicker: Bool) throws {
        let anchor: PickerAnchor = iconPicker ? IconPickerField(selected: "hammer") : Self.checkboxes()
        let parent = KeyRecorder()
        parent.addSubview(anchor)

        anchor.keyDown(with: try TypedKey.tab.event())
        anchor.keyDown(with: try TypedKey.chord("\t", .shift, keyCode: 48).event())

        #expect(parent.keys == [48, 48])
    }

    @Test func aDropdownShowsItsSelectedItem() {
        let items = [
            DropdownItem(title: "Rosé Pine Moon", group: nil, note: nil, isSelected: true),
            DropdownItem(title: "Nord", group: "Bundled", note: "dark", isSelected: false),
        ]
        let dropdown = Dropdown(items: items, selectedIndex: 1) { _ in }
        #expect(dropdown.buttonTitleForTesting == "Nord")

        dropdown.setItems(items, selectedIndex: 0)

        #expect(dropdown.selectedIndex == 0)
        #expect(dropdown.buttonTitleForTesting == "Rosé Pine Moon")
    }

    @Test func checkboxItems_clampToTheRowCountTheyOpenedWith() {
        let checkboxes = Self.checkboxes()

        checkboxes.setItems(
            ["One", "Two", "Three", "Four"].map { CheckboxDropdownItem(title: $0, isChecked: true) },
            title: "All shown")

        #expect(checkboxes.itemsForTesting.count == 3)
    }
}
