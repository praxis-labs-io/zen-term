import AppKit

// A sidebar caption's filter: a button in the accent while it hides anything, that opens a list of check rows in
// sections. The list stays open while rows are checked and unchecked; a second press closes it.
final class SidebarFilterMenu {
    let button: IconButton
    var onPress: () -> Void = {}
    private var popover: ListPopover?
    private var rows: [ListRow] = []
    private var shownSections: [[String]] = []

    init(accessibilityLabel: String) {
        button = IconButton(
            symbol: "line.3.horizontal.decrease", size: SidebarFooter.buttonSize,
            accessibilityLabel: accessibilityLabel
        ) {}
        button.activeLook = .accent
        button.onClick = { [weak self] in self?.onPress() }
    }

    // `onToggle` takes the row's index counted across every section.
    func toggle(_ sections: [[CheckboxDropdownItem]], onToggle: @escaping (Int) -> Void) {
        if popover?.isOpen == true { return close() }
        let popover = ListPopover(anchor: button, anchorToggles: true)
        popover.onSelfClose = { [weak self] in self?.close() }
        let items = sections.flatMap(\.self)
        rows = items.indices.map { index in ListRow(CheckboxDropdown.content(items[index])) { onToggle(index) } }
        var listed: [ListPopover.Row] = []
        var next = 0
        for section in sections where !section.isEmpty {
            if next > 0 { listed.append(.sectionDivider()) }
            listed += rows[next..<next + section.count].map {
                ListPopover.Row(view: $0, height: ChromeMetrics.Height.control)
            }
            next += section.count
        }
        popover.open(rows: listed)
        self.popover = popover
        shownSections = sections.map { $0.map(\.title) }
    }

    // An open list whose options changed under it closes, so no row acts on an option it no longer shows.
    func refresh(_ sections: [[CheckboxDropdownItem]]) {
        let items = sections.flatMap(\.self)
        button.isActive = items.contains { !$0.isChecked }
        guard !rows.isEmpty else { return }
        guard shownSections == sections.map({ $0.map(\.title) }) else { return close() }
        for (row, item) in zip(rows, items) { row.render(CheckboxDropdown.content(item)) }
    }

    var rowsForTesting: [ListRow] { rows }

    func close() {
        popover?.close()
        popover = nil
        rows = []
        shownSections = []
    }
}
