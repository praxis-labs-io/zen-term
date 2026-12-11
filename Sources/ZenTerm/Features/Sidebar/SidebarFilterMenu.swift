import AppKit

// A sidebar caption's filter: a button in the accent while it hides anything, that opens a list of check rows.
// The list stays open while rows are checked and unchecked; a second press closes it.
final class SidebarFilterMenu {
    let button: IconButton
    var onPress: () -> Void = {}
    private var popover: ListPopover?
    private var rows: [ListRow] = []

    init(accessibilityLabel: String) {
        button = IconButton(
            symbol: "line.3.horizontal.decrease", size: SidebarFooter.buttonSize,
            accessibilityLabel: accessibilityLabel
        ) {}
        button.activeLook = .accent
        button.onClick = { [weak self] in self?.onPress() }
    }

    func toggle(_ items: [CheckboxDropdownItem], onToggle: @escaping (Int) -> Void) {
        if popover?.isOpen == true { return close() }
        let popover = ListPopover(anchor: button, anchorToggles: true)
        popover.onSelfClose = { [weak self] in self?.close() }
        rows = items.indices.map { index in ListRow(CheckboxDropdown.content(items[index])) { onToggle(index) } }
        popover.open(rows: rows.map { ListPopover.Row(view: $0, height: ChromeMetrics.Height.control) })
        self.popover = popover
    }

    // An open list whose options changed under it closes, so no row acts on an option it no longer shows.
    func refresh(_ items: [CheckboxDropdownItem]) {
        button.isActive = items.contains { !$0.isChecked }
        guard rows.map(\.title) == items.map(\.title) else { return close() }
        for (row, item) in zip(rows, items) { row.render(CheckboxDropdown.content(item)) }
    }

    var rowsForTesting: [ListRow] { rows }

    func close() {
        popover?.close()
        popover = nil
        rows = []
    }
}
