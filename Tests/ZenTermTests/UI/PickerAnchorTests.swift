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

    @Test func closedArrowsAndTabs_bubbleToTheForm() throws {
        var heard: [String] = []
        let anchor = Self.checkboxes()
        anchor.onArrowUp = { heard.append("up") }
        anchor.onArrowDown = { heard.append("down") }
        anchor.onArrowLeft = { heard.append("left") }
        anchor.onTab = { heard.append("tab") }
        anchor.onBacktab = { heard.append("backtab") }

        for key: TypedKey in [.arrowUp, .arrowDown, .arrowLeft, .tab, .chord("\t", .shift, keyCode: 48)] {
            anchor.keyDown(with: try key.event())
        }

        #expect(heard == ["up", "down", "left", "tab", "backtab"])
        #expect(!anchor.isPopoverOpen)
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
