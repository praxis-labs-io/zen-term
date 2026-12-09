import AppKit

class PopoverPicker: PickerAnchor {
    var title = "" { didSet { renderTitle() } }
    private(set) var list = PickerList()

    let titleLabel = NSTextField(labelWithString: "")
    private(set) lazy var titleLeading = titleLabel.leadingAnchor.constraint(
        equalTo: leadingAnchor, constant: ChromeMetrics.Spacing.controlInset)
    private let queryField = NSTextField()
    private var isEditing = false

    static let rowHeight: CGFloat = ChromeMetrics.Height.control

    var buttonTitleForTesting: String { titleLabel.stringValue }
    var isEditingForTesting: Bool { !queryField.isHidden }
    var listCardFrameForTesting: NSRect { popover.cardFrame }
    func openListForTesting() { openList() }
    func listFilterForTesting(_ event: NSEvent) -> NSEvent? { popover.filterForTesting(event) }
    func moveHighlightForTesting(_ delta: Int) { moveHighlight(delta) }

    func typeForTesting(_ text: String) {
        queryField.stringValue = text
        controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: queryField))
    }

    func fieldCommandForTesting(_ selector: Selector) -> Bool {
        // swiftlint:disable:next ns_text_view_init - a placeholder argument the delegate method ignores, never shown
        control(queryField, textView: NSTextView(), doCommandBy: selector)
    }

    static let plainFont = ChromeType.font(.caption, weight: .medium, face: .mono)

    override init(style: Style = .field, maxListWidth: CGFloat? = nil) {
        super.init(style: style, maxListWidth: maxListWidth)
        let font = style == .field ? ChromeType.font(.body) : Self.plainFont

        titleLabel.font = font
        titleLabel.textColor = Theme.current.chrome.ink(.normal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.lineBreakMode = .byTruncatingTail

        queryField.font = font
        queryField.textColor = Theme.current.chrome.ink(.normal)
        queryField.isBordered = false
        queryField.makeSingleLine()
        queryField.drawsBackground = false
        queryField.focusRingType = .none
        queryField.isHidden = true
        queryField.delegate = self
        queryField.translatesAutoresizingMaskIntoConstraints = false

        addSubview(titleLabel)
        addSubview(queryField)
        NSLayoutConstraint.activate([
            titleLeading,
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            queryField.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            queryField.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        switch style {
        case .field:
            NSLayoutConstraint.activate([
                queryField.trailingAnchor.constraint(
                    equalTo: contentTrailingAnchor, constant: -ChromeMetrics.Spacing.s6),
                contentTrailingAnchor.constraint(
                    greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: ChromeMetrics.Spacing.s6),
            ])
        case .plain:
            titleLeading.constant = Self.plainBleed
            let queryTrailing = queryField.trailingAnchor.constraint(
                equalTo: contentTrailingAnchor, constant: -Self.plainBleed)
            queryTrailing.priority = .defaultHigh
            queryTrailing.isActive = true
        }
        restyle()
    }

    // The plain style's fill reaches this far past its text on each side, so the text holds still as it fills.
    static let plainBleed: CGFloat = ChromeMetrics.Spacing.s4

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func listCatalog() -> PickerList.Catalog { PickerList.Catalog(titles: []) }

    func itemRows() -> [ListPopover.Row] { [] }

    func renderRows() {}

    func highlightedRow() -> NSView? { nil }

    func pick(_ index: Int) {}

    func listDidOpen() {}

    func listDidClose() {}

    func noMatchesText() -> String { "No matches" }

    func styledTitle(isEditing: Bool, isEmphasized: Bool) -> NSAttributedString? { nil }

    /// Rebuilds an open list too: its rows bake in the theme at build time.
    override func reapplyTheme() {
        super.reapplyTheme()
        renderTitle()
        queryField.textColor = Theme.current.chrome.ink(.normal)
        if isEditing { queryField.applyThemedEditor() }
        rebuildOpenList()
    }

    override func hoverDidChange() {
        super.hoverDidChange()
        renderTitle()
    }

    var isEmphasized: Bool { popover.isOpen || showsHover }

    /// Fallback only: an open list normally holds focus in the query field, whose delegate routes its keys.
    override func listKeyDown(_ key: KeyboardFocus.Key?) {
        switch key {
        case .up: moveHighlight(-1)
        case .down: moveHighlight(1)
        case .activate: pickHighlighted()
        default: break
        }
    }

    /// Guarded before building rows: a second open would repoint the rows at views in no card.
    override func openList() {
        guard !popover.isOpen, window?.contentView != nil else { return }
        list.open(listCatalog())
        popover.open(rows: listRows())
        renderRows()
        revealHighlight()
        beginEditing()
        restyle()
        listDidOpen()
    }

    override func closeList() {
        let wasOpen = popover.isOpen
        popover.close()
        guard wasOpen else { return endEditing() }
        listDidSelfClose()
    }

    override func listDidSelfClose() {
        list.close()
        endEditing()
        restyle()
        listDidClose()
    }

    override func absorbsEscape() -> Bool {
        guard !list.query.isEmpty else { return false }
        queryField.stringValue = ""
        applyQuery("")
        return true
    }

    private func beginEditing() {
        queryField.stringValue = ""
        queryField.isHidden = false
        isEditing = true
        renderTitle()
        guard window?.makeFirstResponder(queryField) == true else { return endEditing() }
    }

    /// Restores focus before hiding the field: hiding a first responder dumps focus to the window.
    private func endEditing() {
        let wasEditing = isEditing
        isEditing = false
        if wasEditing, window?.firstResponder === queryField.currentEditor() { window?.makeFirstResponder(self) }
        queryField.isHidden = true
        renderTitle()
    }

    /// Stands in for the query field's placeholder while editing: setting a placeholder mid-edit ends the edit.
    private func renderTitle() {
        if let styled = styledTitle(isEditing: isEditing, isEmphasized: isEmphasized) {
            titleLabel.attributedStringValue = styled
        } else {
            titleLabel.stringValue = title
            titleLabel.textColor = Theme.current.chrome.ink(isEditing ? .muted : .normal)
        }
        titleLabel.isHidden = isEditing && !list.query.isEmpty
    }

    private func moveHighlight(_ delta: Int) {
        guard list.move(delta) else { return }
        renderRows()
        revealHighlight()
    }

    func highlightPointed(_ index: Int) {
        guard popover.isOpen, list.point(at: index) else { return }
        renderRows()
    }

    private func revealHighlight() {
        guard let row = highlightedRow() else { return }
        popover.reveal(row)
    }

    private func pickHighlighted() {
        guard let index = list.pick else { return }
        pick(index)
    }

    func reloadOpenList(keeping kept: Int?) {
        guard popover.isOpen else { return }
        list.reload(listCatalog(), keeping: kept)
        rebuildOpenList()
    }

    private func rebuildOpenList() {
        guard popover.isOpen else { return }
        popover.replace(rows: listRows())
        renderRows()
        revealHighlight()
    }

    /// Skips an unchanged filter: rebuilding the card costs about 22 ms at sixty-five rows.
    private func applyQuery(_ text: String) {
        let redraw = list.type(text, in: listCatalog())
        renderTitle()
        guard popover.isOpen else { return }
        switch redraw {
        case .none: break
        case .highlight:
            renderRows()
            revealHighlight()
        case .rows: rebuildOpenList()
        }
    }

    private func listRows() -> [ListPopover.Row] {
        let rows = itemRows()
        return list.visible.isEmpty
            ? [ListPopover.Row(view: Self.noMatchesRow(noMatchesText()), height: Self.rowHeight)] : rows
    }

    private static func noMatchesRow(_ text: String) -> NSView {
        let label = EmptyStateLabel(text)
        let host = NSView()
        host.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: ChromeMetrics.Spacing.controlInset),
            label.trailingAnchor.constraint(
                lessThanOrEqualTo: host.trailingAnchor, constant: -ChromeMetrics.Spacing.controlInset),
            label.centerYAnchor.constraint(equalTo: host.centerYAnchor),
        ])
        return host
    }
}

extension PopoverPicker: NSTextFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        applyQuery(queryField.stringValue)
    }

    /// Takes Tab back from the field editor: `selectNextKeyView` would land focus on the hidden field.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveUp(_:)): moveHighlight(-1)
        case #selector(NSResponder.moveDown(_:)): moveHighlight(1)
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertLineBreak(_:)):
            pickHighlighted()
        case #selector(NSResponder.insertTab(_:)):
            closeList()
            onTab?()
        case #selector(NSResponder.insertBacktab(_:)):
            closeList()
            onBacktab?()
        default: return false
        }
        return true
    }
}
