import AppKit

final class AddressPicker: NSObject {
    struct State {
        enum Submit: Equatable {
            case pick(PageAddressList.Pick)
            case text(String)
        }

        private(set) var input = ""
        private(set) var typed = ""
        private(set) var isOpen = false
        private(set) var suggestions = FieldSuggestions(highlightsFirstMatch: false)
        private var held: PageAddressList?

        var shown: [FieldSuggestions.Section] { suggestions.shown }
        var matches: [FieldSuggestions.Suggestion] { suggestions.matches }
        var highlighted: Int? { suggestions.highlighted }
        var pick: PageAddressList.Pick? { suggestions.pick.flatMap { held?.pick(of: $0) } }

        // The pre-filled address is not a query, so every section shows until a key is typed.
        mutating func open(address: String, list: PageAddressList?) {
            isOpen = true
            input = address
            typed = ""
            load(list)
        }

        mutating func type(_ text: String, reload: () -> PageAddressList?) {
            input = text
            typed = text
            guard held != nil else { return load(reload()) }
            suggestions.query(text)
        }

        mutating func keepsArrow(_ delta: Int) -> Bool {
            guard isOpen else { return false }
            return suggestions.keepsArrow(delta, query: typed)
        }

        mutating func point(at index: Int) -> Bool {
            guard isOpen else { return false }
            return suggestions.point(at: index)
        }

        mutating func clearHistory(reload: (() -> PageAddressList?)?) {
            held = nil
            if let reload { load(reload()) }
        }

        func pick(of suggestion: FieldSuggestions.Suggestion) -> PageAddressList.Pick? {
            held?.pick(of: suggestion)
        }

        func submitAction(currentText: String? = nil) -> Submit {
            if let pick { return .pick(pick) }
            return .text(currentText ?? input)
        }

        mutating func close() {
            isOpen = false
            suggestions.close()
            held = nil
        }

        private mutating func load(_ list: PageAddressList?) {
            held = list
            suggestions.setSections(list?.sections ?? [])
            suggestions.query(typed)
        }
    }

    static let placeholder = "Enter URL or file path"
    private static let rowHeight: CGFloat = ChromeMetrics.Height.control

    var source: (() -> PageAddressList)?
    var onSubmit: ((String) -> Bool)?
    var onPick: ((PageAddressList.Pick) -> Void)?
    var onDismiss: (() -> Void)?
    var onFocusLost: (() -> Void)?

    let inputField = NSTextField()
    private let inputHeader = NSView()
    private let popover: ListPopover
    private(set) var state = State()
    private var rowViews: [ListRow] = []

    var isOpen: Bool { popover.isOpen }
    var pick: PageAddressList.Pick? { state.pick }
    var cardFrame: NSRect? { popover.cardFrame }
    var cardView: NSView? { popover.cardView }
    var shownRowCount: Int { rowViews.count }
    var shownSections: [FieldSuggestions.Section] { state.shown }

    init(anchor: NSView, boundsView: NSView) {
        inputHeader.translatesAutoresizingMaskIntoConstraints = false
        inputField.font = ChromeType.font(.body)
        inputField.isBordered = false
        inputField.drawsBackground = false
        inputField.focusRingType = .none
        inputField.makeSingleLine()
        inputField.textColor = Theme.current.chrome.ink(.normal)
        inputField.translatesAutoresizingMaskIntoConstraints = false
        inputHeader.addSubview(inputField)
        NSLayoutConstraint.activate([
            inputHeader.heightAnchor.constraint(equalToConstant: ChromeMetrics.Height.lg),
            inputField.leadingAnchor.constraint(
                equalTo: inputHeader.leadingAnchor, constant: ChromeMetrics.Spacing.s12),
            inputField.trailingAnchor.constraint(
                equalTo: inputHeader.trailingAnchor, constant: -ChromeMetrics.Spacing.s12),
            inputField.centerYAnchor.constraint(equalTo: inputHeader.centerYAnchor),
        ])

        popover = ListPopover(
            anchor: anchor, anchorToggles: true, boundsView: boundsView, maxWidth: ChromeMetrics.Modal.palette,
            headerView: inputHeader)
        super.init()
        inputField.delegate = self
        applyPlaceholder()
        popover.onSelfClose = { [weak self] in self?.handleDismiss() }
        NotificationCenter.default.addObserver(
            self, selector: #selector(pageHistoryCleared), name: .pageHistoryDidClear, object: nil)
    }

    func open(address: String = "") {
        inputField.stringValue = address
        state.open(address: address, list: source?())
        refreshPopover(opening: true)
        guard popover.isOpen else { return }
        focusInput(selectAll: !address.isEmpty)
    }

    func type(_ text: String) {
        if inputField.stringValue != text { inputField.stringValue = text }
        state.type(text, reload: { source?() })
        refreshPopover(opening: false)
    }

    func keepsArrow(_ delta: Int) -> Bool {
        guard isOpen, state.keepsArrow(delta) else { return false }
        applyHighlight()
        return true
    }

    func submitCurrent() {
        switch state.submitAction(currentText: inputField.currentEditor()?.string ?? inputField.stringValue) {
        case .pick(let pick):
            choose(pick)
        case .text(let text):
            guard onSubmit?(text) == true else {
                NSSound.beep()
                return
            }
            close()
            onDismiss?()
        }
    }

    func cancel() {
        guard isOpen else { return }
        close()
        onDismiss?()
    }

    func close() {
        state.close()
        rowViews = []
        popover.close()
    }

    func refit() { popover.refit() }

    func reapplyTheme() {
        inputField.textColor = Theme.current.chrome.ink(.normal)
        inputField.applyThemedEditor()
        applyPlaceholder()
        guard isOpen else { return }
        popover.reapplyTheme()
        refreshPopover(opening: false)
    }

    @objc private func pageHistoryCleared() {
        state.clearHistory(reload: isOpen ? { self.source?() } : nil)
        if isOpen { refreshPopover(opening: false) }
    }

    private func focusInput(selectAll: Bool) {
        guard isOpen, let window = inputField.window else { return }
        window.makeFirstResponder(inputField)
        inputField.applyThemedEditor()
        if selectAll { inputField.currentEditor()?.selectAll(nil) }
    }

    private func applyPlaceholder() {
        inputField.placeholderAttributedString = NSAttributedString(
            string: Self.placeholder,
            attributes: [
                .foregroundColor: Theme.current.chrome.ink(.muted),
                .font: inputField.font ?? ChromeType.font(.body),
            ])
    }

    private func choose(_ pick: PageAddressList.Pick) {
        close()
        onDismiss?()
        onPick?(pick)
    }

    private func handleDismiss() {
        state.close()
        rowViews = []
        onDismiss?()
    }

    private func refreshPopover(opening: Bool) {
        let rows = buildRows()
        if !popover.isOpen {
            guard opening else { return }
            popover.open(rows: rows)
        } else {
            popover.replace(rows: rows)
        }
        applyHighlight()
    }

    private func applyHighlight() {
        let highlighted = state.highlighted
        if let highlighted, rowViews.indices.contains(highlighted) { popover.reveal(rowViews[highlighted]) }
        for (index, row) in rowViews.enumerated() { row.isHighlighted = index == highlighted }
    }

    private func highlightPointed(_ index: Int) {
        guard state.point(at: index) else { return }
        for (position, row) in rowViews.enumerated() { row.isHighlighted = position == index }
    }

    private func buildRows() -> [ListPopover.Row] {
        rowViews = []
        var rows: [ListPopover.Row] = []
        for section in state.shown {
            if !rows.isEmpty { rows.append(.sectionDivider()) }
            if let caption = section.caption { rows.append(.header(caption)) }
            for suggestion in section.suggestions {
                let index = rowViews.count
                let row = ListRow(suggestion.row) { [weak self] in
                    guard let self, let pick = state.pick(of: suggestion) else { return }
                    choose(pick)
                }
                row.onPointerEnter = { [weak self] in self?.highlightPointed(index) }
                rowViews.append(row)
                rows.append(ListPopover.Row(view: row, height: Self.rowHeight))
            }
        }
        return rows
    }
}

extension AddressPicker: NSTextFieldDelegate {
    func controlTextDidChange(_ notification: Notification) {
        type(inputField.currentEditor()?.string ?? inputField.stringValue)
    }

    // Focus moved away (for example Focus Next Pane or Palette): close without snapping focus back to the old page.
    func controlTextDidEndEditing(_ notification: Notification) {
        guard isOpen else { return }
        close()
        onFocusLost?()
    }

    // An IME composition owns Return, Esc and arrows, as in Find.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertLineBreak(_:)):
            guard !textView.hasMarkedText() else { return false }
            submitCurrent()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            guard !textView.hasMarkedText() else { return false }
            cancel()
            return true
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
            guard !textView.hasMarkedText() else { return false }
            return keepsArrow(sel == #selector(NSResponder.moveDown(_:)) ? 1 : -1)
        default:
            return false
        }
    }
}
