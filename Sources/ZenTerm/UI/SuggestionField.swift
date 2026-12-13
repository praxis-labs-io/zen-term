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

    private let leading: ListRow.Leading
    private lazy var list: SuggestionList = {
        let list = SuggestionList(anchor: box)
        list.onPick = { [weak self] in self?.commit($0.text) }
        return list
    }()

    var text: String { box.text }
    var isListOpen: Bool { list.isOpen }

    #if DEBUG
        func listFilterForTesting(_ event: NSEvent) -> NSEvent? { list.filterForTesting(event) }
        var suggestionsForTesting: FieldSuggestions { list.suggestions }
    #endif

    init(placeholder: String, leading: ListRow.Leading, font: NSFont? = nil) {
        box = FieldBox(placeholder: placeholder)
        self.leading = leading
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
            list.query(text)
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
        let suggestions = items.enumerated().map { index, item in
            FieldSuggestions.Suggestion(
                id: index, text: item, row: ListRow.Content(title: item, note: notes[item], leading: leading))
        }
        list.setSections([FieldSuggestions.Section(suggestions: suggestions)])
        guard !text.isEmpty, (window?.firstResponder as? NSText)?.delegate === box.field else { return }
        list.query(text)
    }

    func setText(_ value: String) {
        box.setText(value)
        closeList()
    }

    func repositionList() { list.reposition() }

    func closeList() { list.close() }

    private func arrow(_ delta: Int) {
        guard !list.keepsArrow(delta, query: text) else { return }
        (delta < 0 ? onArrowUp : onArrowDown)?()
    }

    private func enter() {
        guard let pick = list.pick else {
            onEnter?()
            return
        }
        commit(pick.text)
    }

    private func commit(_ suggestion: String) {
        box.setText(suggestion)
        closeList()
        onChange?()
    }

    func reapplyTheme() { list.reapplyTheme() }
}
