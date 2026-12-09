import AppKit

/// A `ListPopover`, not a `Dropdown`, so the text field keeps first responder while the list is up.
final class SuggestionField: NSView, ThemeReapplying {
    let box: FieldBox
    var field: NSTextField { box.field }

    var onChange: (() -> Void)?
    var onArrowUp: (() -> Void)?
    var onArrowDown: (() -> Void)?
    var onTab: (() -> Void)?
    var onBacktab: (() -> Void)?
    var onEnter: (() -> Void)?
    var onSubmit: (() -> Void)?

    private var suggestions: FieldSuggestions
    private lazy var popover = ListPopover(anchor: box)
    private var rowViews: [ListRow] = []

    private static let rowHeight: CGFloat = ChromeMetrics.Height.control

    var text: String { box.text }
    var isListOpen: Bool { popover.isOpen }

    #if DEBUG
        func listFilterForTesting(_ event: NSEvent) -> NSEvent? { popover.filterForTesting(event) }
        var suggestionsForTesting: FieldSuggestions { suggestions }
    #endif

    init(placeholder: String, leading: ListRow.Leading, font: NSFont? = nil) {
        box = FieldBox(placeholder: placeholder)
        suggestions = FieldSuggestions(leading: leading)
        super.init(frame: .zero)
        if let font {
            box.field.font = font
            box.setPlaceholder(placeholder)
        }
        translatesAutoresizingMaskIntoConstraints = false
        addSubview(box)
        NSLayoutConstraint.activate([
            box.leadingAnchor.constraint(equalTo: leadingAnchor),
            box.trailingAnchor.constraint(equalTo: trailingAnchor),
            box.topAnchor.constraint(equalTo: topAnchor),
            box.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        box.onChange = { [weak self] in
            guard let self else { return }
            suggestions.query(text)
            showSuggestions(reload: true)
            onChange?()
        }
        box.onArrowUp = { [weak self] in self?.arrow(-1) }
        box.onArrowDown = { [weak self] in self?.arrow(1) }
        box.onTab = { [weak self] in
            self?.closeList()
            self?.onTab?()
        }
        box.onBacktab = { [weak self] in
            self?.closeList()
            self?.onBacktab?()
        }
        box.onEnter = { [weak self] in self?.enter() }
        box.onSubmit = { [weak self] in
            self?.closeList()
            self?.onSubmit?()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { closeList() }
    }

    // A list that arrives while the person is typing shows for what they have typed.
    func setSuggestions(_ items: [String], notes: [String: String] = [:]) {
        suggestions.setSuggestions(items, notes: notes)
        guard !text.isEmpty, (window?.firstResponder as? NSText)?.delegate === box.field else { return }
        suggestions.query(text)
        showSuggestions(reload: true)
    }

    func setText(_ value: String) {
        box.setText(value)
        closeList()
    }

    func repositionList() {
        guard popover.isOpen else { return }
        popover.reposition()
    }

    func closeList() {
        suggestions.close()
        guard popover.isOpen else { return }
        popover.close()
        rowViews = []
    }

    private func arrow(_ delta: Int) {
        guard suggestions.keepsArrow(delta, query: text) else {
            (delta < 0 ? onArrowUp : onArrowDown)?()
            return
        }
        showSuggestions(reload: false)
    }

    private func highlightPointed(_ index: Int) {
        guard suggestions.point(at: index) else { return }
        for (position, row) in rowViews.enumerated() { row.isHighlighted = position == index }
    }

    private func enter() {
        guard let pick = suggestions.pick else {
            onEnter?()
            return
        }
        commit(pick)
    }

    private func commit(_ suggestion: String) {
        box.setText(suggestion)
        closeList()
        onChange?()
    }

    private func showSuggestions(reload: Bool) {
        guard suggestions.isOpen else { return closeList() }
        if !popover.isOpen {
            popover.onSelfClose = { [weak self] in
                self?.suggestions.close()
                self?.rowViews = []
            }
            popover.open(rows: buildRows())
        } else if reload {
            popover.replace(rows: buildRows())
        }
        renderRows()
    }

    private func buildRows() -> [ListPopover.Row] {
        rowViews = zip(suggestions.rows, suggestions.matches).enumerated().map { index, pair in
            let row = ListRow(pair.0) { [weak self] in self?.commit(pair.1) }
            row.onPointerEnter = { [weak self] in self?.highlightPointed(index) }
            return row
        }
        return rowViews.map { ListPopover.Row(view: $0, height: Self.rowHeight) }
    }

    private func renderRows() {
        let highlighted = suggestions.highlighted
        if rowViews.indices.contains(highlighted) { popover.reveal(rowViews[highlighted]) }
        for (index, row) in rowViews.enumerated() { row.isHighlighted = index == highlighted }
    }

    func reapplyTheme() {
        guard popover.isOpen else { return }
        showSuggestions(reload: true)
    }
}
