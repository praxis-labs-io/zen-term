import AppKit

// A web pane's address picker: an editable URL input pinned atop a filterable list of pane history, open pages and recent pages.
final class AddressPicker: NSObject {
    static let placeholder = "Enter URL or file path"
    private static let rowHeight: CGFloat = ChromeMetrics.Height.control

    var source: (() -> PageAddressList)?
    var onSubmit: ((String) -> Bool)?
    var onPick: ((PageAddressList.Pick) -> Void)?
    var onDismiss: (() -> Void)?

    let inputField = NSTextField()
    private let inputHeader = NSView()
    private let popover: ListPopover
    private var suggestions = FieldSuggestions(highlightsFirstMatch: false)
    private var rowViews: [ListRow] = []
    private var held: PageAddressList?
    private var typed = ""

    var isOpen: Bool { popover.isOpen }
    var pick: PageAddressList.Pick? { suggestions.pick.flatMap { held?.pick(of: $0) } }
    var cardFrame: NSRect? { popover.cardFrame }
    var cardView: NSView? { popover.cardView }
    var shownRowCount: Int { rowViews.count }
    var shownSections: [FieldSuggestions.Section] { suggestions.shown }

    init(anchor: NSView, boundsView: NSView, host: (() -> NSView?)? = nil) {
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
            headerView: inputHeader, host: host)
        super.init()
        inputField.delegate = self
        applyPlaceholder()
        popover.onSelfClose = { [weak self] in self?.handleDismiss() }
        NotificationCenter.default.addObserver(
            self, selector: #selector(pageHistoryCleared), name: .pageHistoryDidClear, object: nil)
    }

    // The pre-filled address is not a query, so every section shows until a key is typed.
    func open(address: String = "") {
        typed = ""
        inputField.stringValue = address
        reloadSource(opening: true)
        focusInput(selectAll: !address.isEmpty)
    }

    func type(_ text: String) {
        typed = text
        if inputField.stringValue != text { inputField.stringValue = text }
        guard held != nil else { return reloadSource(opening: false) }
        suggestions.query(text)
        refreshPopover(opening: false)
    }

    func keepsArrow(_ delta: Int) -> Bool {
        guard isOpen, suggestions.keepsArrow(delta, query: typed) else { return false }
        applyHighlight()
        return true
    }

    func submitCurrent() {
        if let pick {
            choose(pick)
            return
        }
        let text = inputField.currentEditor()?.string ?? inputField.stringValue
        guard onSubmit?(text) == true else {
            NSSound.beep()
            return
        }
        close()
        onDismiss?()
    }

    func cancel() {
        guard isOpen else { return }
        close()
        onDismiss?()
    }

    func close() {
        suggestions.close()
        held = nil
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
        held = nil
        if isOpen { reloadSource(opening: false) }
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
        suggestions.close()
        held = nil
        rowViews = []
        onDismiss?()
    }

    private func reloadSource(opening: Bool) {
        let fresh = source?()
        held = fresh
        suggestions.setSections(fresh?.sections ?? [])
        suggestions.query(typed)
        refreshPopover(opening: opening)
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
        let highlighted = suggestions.highlighted
        if let highlighted, rowViews.indices.contains(highlighted) { popover.reveal(rowViews[highlighted]) }
        for (index, row) in rowViews.enumerated() { row.isHighlighted = index == highlighted }
    }

    private func highlightPointed(_ index: Int) {
        guard suggestions.point(at: index) else { return }
        for (position, row) in rowViews.enumerated() { row.isHighlighted = position == index }
    }

    private func buildRows() -> [ListPopover.Row] {
        rowViews = []
        var rows: [ListPopover.Row] = []
        for section in suggestions.shown {
            if !rows.isEmpty { rows.append(.sectionDivider()) }
            if let caption = section.caption { rows.append(.header(caption)) }
            for suggestion in section.suggestions {
                let index = rowViews.count
                let row = ListRow(suggestion.row) { [weak self] in
                    guard let self, let pick = held?.pick(of: suggestion) else { return }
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
