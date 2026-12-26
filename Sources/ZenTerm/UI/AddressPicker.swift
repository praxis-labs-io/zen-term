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
        private var isStale = false

        var sections: [FieldSuggestions.Section] { held?.sections ?? [] }
        var shown: [FieldSuggestions.Section] { suggestions.shown }
        var matches: [FieldSuggestions.Suggestion] { suggestions.matches }
        var highlighted: Int? { suggestions.highlighted }
        var inputHint: HintFooter.Hint? {
            input.allSatisfy(\.isWhitespace) ? nil : PageAddressList.openHint
        }
        var pick: PageAddressList.Pick? { suggestions.pick.flatMap { held?.pick(of: $0) } }

        // The pre-filled address is not a query, so every section shows until a key is typed.
        mutating func open(address: String, list: PageAddressList?) {
            isOpen = true
            input = address
            typed = ""
            load(list)
        }

        @discardableResult
        mutating func type(_ text: String, reload: () -> PageAddressList?) -> Bool {
            input = text
            typed = text
            guard held != nil, !isStale else {
                load(reload())
                return true
            }
            suggestions.query(text)
            return false
        }

        mutating func keepsArrow(_ delta: Int) -> Bool {
            guard isOpen else { return false }
            return suggestions.keepsArrow(delta, query: typed)
        }

        mutating func clearHistory(reload: (() -> PageAddressList?)?) {
            held = nil
            if let reload { load(reload()) }
        }

        // A row already highlighted is about to be picked, so the list holds still until typing resumes.
        mutating func filesChanged(whileHighlighted: Bool, reload: (() -> PageAddressList?)?) {
            guard whileHighlighted else { return clearHistory(reload: reload) }
            isStale = true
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
            isStale = false
            suggestions.setSections(list?.sections ?? [])
            suggestions.query(typed)
        }
    }

    static let placeholder = "Enter URL or file path"

    var source: (() -> PageAddressList)?
    var onSubmit: ((String) -> Bool)?
    var onPick: ((PageAddressList.Pick) -> Void)?
    var onDismiss: (() -> Void)?
    var onFocusLost: (() -> Void)?

    let inputField = NSTextField()
    private let inputHeader = NSView()
    private let searchGlyph = NSImageView()
    private let list: SuggestionList
    private(set) var state = State()

    var isOpen: Bool { list.isOpen }
    var pick: PageAddressList.Pick? { list.pick.flatMap { state.pick(of: $0) } }
    var cardFrame: NSRect? { list.cardFrame }
    var cardView: NSView? { list.cardView }
    var shownRowCount: Int { list.rowCount }
    var shownSections: [FieldSuggestions.Section] { list.suggestions.shown }

    init(anchor: NSView, boundsView: NSView) {
        inputHeader.translatesAutoresizingMaskIntoConstraints = false
        searchGlyph.image = IconCatalog.image("magnifyingglass", pointSize: ChromeMetrics.Icon.md, weight: .regular)
        searchGlyph.contentTintColor = Theme.current.chrome.ink(.muted)
        searchGlyph.setContentHuggingPriority(.required, for: .horizontal)
        searchGlyph.translatesAutoresizingMaskIntoConstraints = false
        inputHeader.addSubview(searchGlyph)
        inputField.font = ChromeType.font(.title, weight: .regular)
        inputField.isBordered = false
        inputField.drawsBackground = false
        inputField.focusRingType = .none
        inputField.makeSingleLine()
        inputField.textColor = Theme.current.chrome.ink(.normal)
        inputField.translatesAutoresizingMaskIntoConstraints = false
        inputHeader.addSubview(inputField)
        NSLayoutConstraint.activate([
            inputHeader.heightAnchor.constraint(equalToConstant: ChromeMetrics.Height.xl),
            searchGlyph.leadingAnchor.constraint(
                equalTo: inputHeader.leadingAnchor, constant: ChromeMetrics.Spacing.s12),
            searchGlyph.centerYAnchor.constraint(equalTo: inputHeader.centerYAnchor),
            inputField.leadingAnchor.constraint(
                equalTo: searchGlyph.trailingAnchor, constant: ChromeMetrics.Spacing.s8),
            inputField.trailingAnchor.constraint(
                equalTo: inputHeader.trailingAnchor, constant: -ChromeMetrics.Spacing.s12),
            inputField.centerYAnchor.constraint(equalTo: inputHeader.centerYAnchor),
        ])

        list = SuggestionList(
            anchor: anchor, anchorToggles: true, highlightsFirstMatch: false, allowsEmpty: true,
            boundsView: boundsView, boundsInset: ChromeMetrics.Spacing.s16, maxWidth: ChromeMetrics.Modal.palette,
            headerView: inputHeader, showsFooter: true)
        super.init()
        inputField.delegate = self
        applyPlaceholder()
        list.onPick = { [weak self] suggestion in
            guard let self, let pick = state.pick(of: suggestion) else { return }
            choose(pick)
        }
        list.onSelfClose = { [weak self] in self?.handleDismiss() }
        NotificationCenter.default.addObserver(
            self, selector: #selector(pageHistoryCleared), name: .pageHistoryDidClear, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(pageFilesChanged), name: .pageHistoryFilesDidChange, object: nil)
    }

    func holdsResponder(_ view: NSView) -> Bool {
        isOpen && (view === inputField || view === inputField.currentEditor())
    }

    func open(address: String = "") {
        if isOpen, let editor = inputField.currentEditor() { return editor.selectAll(nil) }
        inputField.stringValue = address
        state.open(address: address, list: source?())
        list.setSections(state.sections)
        list.defaultHint = state.inputHint
        list.query("")
        guard list.isOpen else { return }
        focusInput(selectAll: !address.isEmpty)
    }

    func type(_ text: String) {
        if inputField.stringValue != text { inputField.stringValue = text }
        if state.type(text, reload: { source?() }) { list.setSections(state.sections) }
        list.defaultHint = state.inputHint
        list.query(text, openIfClosed: false)
    }

    func keepsArrow(_ delta: Int) -> Bool {
        guard isOpen else { return false }
        return list.keepsArrow(delta, query: state.typed)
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
        state.close()
        list.close()
    }

    func refit() { list.refit() }

    func reapplyTheme() {
        searchGlyph.contentTintColor = Theme.current.chrome.ink(.muted)
        inputField.textColor = Theme.current.chrome.ink(.normal)
        inputField.applyThemedEditor()
        applyPlaceholder()
        list.reapplyTheme()
    }

    @objc private func pageHistoryCleared() {
        state.clearHistory(reload: isOpen ? { self.source?() } : nil)
        showReloadedList()
    }

    private func showReloadedList() {
        guard isOpen else { return }
        list.setSections(state.sections)
        list.query(state.typed, openIfClosed: false)
    }

    @objc private func pageFilesChanged() {
        let holdsStill = pick != nil
        state.filesChanged(whileHighlighted: holdsStill, reload: isOpen ? { self.source?() } : nil)
        if !holdsStill { showReloadedList() }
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
                .font: inputField.font ?? ChromeType.font(.title, weight: .regular),
            ])
    }

    private func choose(_ pick: PageAddressList.Pick) {
        close()
        onDismiss?()
        onPick?(pick)
    }

    private func handleDismiss() {
        state.close()
        onDismiss?()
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
            if !KeyboardFocus.isKeyRepeating { submitCurrent() }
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
