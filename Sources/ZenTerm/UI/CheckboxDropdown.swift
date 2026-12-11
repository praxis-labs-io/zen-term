import AppKit

struct CheckboxDropdownItem: Equatable {
    let title: String
    let isChecked: Bool
    let note: String?

    init(title: String, isChecked: Bool, note: String? = nil) {
        self.title = title
        self.isChecked = isChecked
        self.note = note
    }
}

final class CheckboxDropdown: PopoverPicker {
    private(set) var items: [CheckboxDropdownItem]
    private let onToggle: (Int) -> Void
    /// Fixed at init; `setItems` clamps to it so arrowing never reaches a row that was not rendered.
    private let rowCount: Int

    var onClosed: (() -> Void)?
    var restingIndices: [Int]?

    private var rowViews: [ListRow] = []

    var shownSummaryForTesting: String? { titleLabel.isHidden ? nil : titleLabel.stringValue }
    var itemsForTesting: [CheckboxDropdownItem] { items }
    var rowViewsForTesting: [NSView] { rowViews }

    init(title: String, items: [CheckboxDropdownItem], onToggle: @escaping (Int) -> Void) {
        self.items = items
        self.rowCount = items.count
        self.onToggle = onToggle
        super.init()
        self.title = title
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setItems(_ items: [CheckboxDropdownItem], title: String) {
        self.items = Array(items.prefix(rowCount))
        self.title = title
        renderRows()
    }

    override func listCatalog() -> PickerList.Catalog {
        PickerList.Catalog(
            titles: items.map(\.title), restingOrder: restingIndices.map { $0.filter(items.indices.contains) })
    }

    override func pick(_ index: Int) {
        guard items.indices.contains(index) else { return }
        highlightPointed(index)
        onToggle(index)
        renderRows()
    }

    override func listDidClose() {
        rowViews = []
        guard let closed = onClosed else { return }
        onClosed = nil
        closed()
    }

    override func highlightedRow() -> NSView? {
        guard let position = list.visible.firstIndex(of: list.highlighted), rowViews.indices.contains(position) else {
            return nil
        }
        return rowViews[position]
    }

    override func renderRows() {
        for (row, index) in zip(rowViews, list.visible) {
            guard items.indices.contains(index) else { continue }
            row.render(Self.content(items[index]))
            row.isHighlighted = isPopoverOpen && index == list.highlighted
        }
    }

    override func itemRows() -> [ListPopover.Row] {
        rowViews = list.visible.map { index in
            let content = items.indices.contains(index) ? Self.content(items[index]) : ListRow.Content(title: "")
            let row = ListRow(content) { [weak self] in self?.pick(index) }
            row.onPointerEnter = { [weak self] in self?.highlightPointed(index) }
            return row
        }
        return rowViews.map { ListPopover.Row(view: $0, height: Self.rowHeight) }
    }

    // The box leads the row as a process chip, so it matches the chips beside it in every list.
    static func content(_ item: CheckboxDropdownItem) -> ListRow.Content {
        ListRow.Content(
            title: item.title, note: item.note,
            leading: .process(item.isChecked ? .checked : .unchecked, style: .solid),
            ink: item.isChecked ? .normal : .muted)
    }
}
