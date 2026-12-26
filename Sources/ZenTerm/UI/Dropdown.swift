import AppKit

struct DropdownItem: Equatable {
    let title: String
    let group: String?
    let note: String?
    let isSelected: Bool
    let leading: ListRow.Leading?

    init(title: String, group: String?, note: String?, isSelected: Bool, leading: ListRow.Leading? = nil) {
        self.title = title
        self.group = group
        self.note = note
        self.isSelected = isSelected
        self.leading = leading
    }
}

final class Dropdown: PopoverPicker {
    private(set) var selectedIndex: Int
    private var items: [DropdownItem]
    private let onChange: (Int) -> Void

    private var leadingGlyph: NSView?
    private var rowViews: [(index: Int, row: ListRow)] = []

    init(
        items: [DropdownItem], selectedIndex: Int, maxListWidth: CGFloat? = nil, onChange: @escaping (Int) -> Void
    ) {
        self.items = items
        self.selectedIndex = selectedIndex
        self.onChange = onChange
        super.init(maxListWidth: maxListWidth)
        setAccessibilityElement(true)
        setAccessibilityRole(.popUpButton)
        renderSelection()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setItems(_ items: [DropdownItem], selectedIndex: Int) {
        self.items = items
        self.selectedIndex = min(max(selectedIndex, 0), max(0, items.count - 1))
        renderSelection()
    }

    private func renderSelection() {
        let item = items.indices.contains(selectedIndex) ? items[selectedIndex] : nil
        title = item?.title ?? ""
        setAccessibilityValue(title)
        leadingGlyph?.removeFromSuperview()
        leadingGlyph = item?.leading.map { ListRow.leadingGlyph($0, Theme.current.chrome) }
        guard let leadingGlyph else {
            titleLeading.isActive = true
            return
        }
        titleLeading.isActive = false
        leadingGlyph.translatesAutoresizingMaskIntoConstraints = false
        addSubview(leadingGlyph)
        NSLayoutConstraint.activate([
            leadingGlyph.leadingAnchor.constraint(equalTo: leadingAnchor, constant: ChromeMetrics.Spacing.controlInset),
            leadingGlyph.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.leadingAnchor.constraint(
                equalTo: leadingGlyph.trailingAnchor, constant: ChromeMetrics.Spacing.s6),
        ])
    }

    override func accessibilityPerformPress() -> Bool {
        window?.makeFirstResponder(self)
        popover.isOpen ? closeList() : openList()
        return true
    }

    var leadingGlyphForTesting: NSView? { leadingGlyph }

    override func reapplyTheme() {
        renderSelection()
        super.reapplyTheme()
    }

    override func listCatalog() -> PickerList.Catalog {
        PickerList.Catalog(titles: items.map(\.title), opening: selectedIndex)
    }

    override func pick(_ index: Int) {
        selectedIndex = index
        renderSelection()
        closeList()
        onChange(selectedIndex)
        window?.makeFirstResponder(self)
    }

    override func listDidClose() { rowViews = [] }

    override func highlightedRow() -> NSView? { rowViews.first { $0.index == list.highlighted }?.row }

    override func renderRows() {
        for (index, row) in rowViews { row.isHighlighted = index == list.highlighted }
    }

    override func itemRows() -> [ListPopover.Row] {
        rowViews = []
        var lines: [ListPopover.Row] = []
        var previousGroup: String?
        for index in list.visible {
            let item = items[index]
            if list.query.isEmpty, let group = item.group, group != previousGroup {
                lines.append(.header(group))
            }
            previousGroup = item.group
            let content = ListRow.Content(
                title: item.title, note: item.note, leading: item.leading,
                trailing: item.isSelected ? .check : nil)
            let row = ListRow(content) { [weak self] in self?.pick(index) }
            row.onPointerEnter = { [weak self] in self?.highlightPointed(index) }
            rowViews.append((index, row))
            lines.append(ListPopover.Row(view: row, height: Self.rowHeight))
        }
        return lines
    }
}
