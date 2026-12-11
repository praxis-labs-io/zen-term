import AppKit

// A sidebar caption's filter: a button in the accent while it hides anything, that opens a list of check rows in
// titled sections. The list stays open while rows are checked and unchecked; a second press closes it.
final class SidebarFilterMenu {
    struct Section {
        let title: String
        let items: [CheckboxDropdownItem]
    }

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

    func toggle(_ sections: [Section], onToggle: @escaping (Int) -> Void) {
        if popover?.isOpen == true { return close() }
        let popover = ListPopover(anchor: button, anchorToggles: true, growsToRoom: true)
        popover.onSelfClose = { [weak self] in self?.close() }
        let items = sections.flatMap(\.items)
        rows = items.indices.map { index in ListRow(CheckboxDropdown.content(items[index])) { onToggle(index) } }
        var listed: [ListPopover.Row] = []
        var next = 0
        for section in sections where !section.items.isEmpty {
            if next > 0 { listed.append(.sectionDivider()) }
            listed.append(.header(section.title, inset: ListRow.checkboxInset))
            listed += rows[next..<next + section.items.count].map {
                ListPopover.Row(view: $0, height: ChromeMetrics.Height.control)
            }
            next += section.items.count
        }
        popover.open(rows: listed)
        self.popover = popover
        shownSections = Self.titles(sections)
    }

    // An open list whose options changed under it closes, so no row acts on an option it no longer shows.
    func refresh(_ sections: [Section]) {
        let items = sections.flatMap(\.items)
        button.isActive = items.contains { !$0.isChecked }
        guard !rows.isEmpty else { return }
        guard shownSections == Self.titles(sections) else { return close() }
        for (row, item) in zip(rows, items) { row.render(CheckboxDropdown.content(item)) }
    }

    private static func titles(_ sections: [Section]) -> [[String]] {
        sections.map { [$0.title] + $0.items.map(\.title) }
    }

    var rowsForTesting: [ListRow] { rows }

    func close() {
        popover?.close()
        popover = nil
        rows = []
        shownSections = []
    }
}
