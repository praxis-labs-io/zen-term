import AppKit

/// A field's suggestions on screen. A `ListPopover`, not a `Dropdown`, so the field keeps first responder while the
/// list is up. Owners close it from `viewDidMoveToWindow`, as `ListPopover` asks.
final class SuggestionList {
    var onPick: ((FieldSuggestions.Suggestion) -> Void)?
    var onSelfClose: (() -> Void)?

    private(set) var suggestions: FieldSuggestions
    private let popover: ListPopover
    private let allowsEmpty: Bool
    private let footer: HintFooter?
    private let defaultHint: HintFooter.Hint?
    private var rowViews: [ListRow] = []

    private static let rowHeight: CGFloat = ChromeMetrics.Height.control

    var isOpen: Bool { popover.isOpen }
    var pick: FieldSuggestions.Suggestion? { suggestions.pick }
    var cardFrame: NSRect? { popover.cardFrame }
    var cardView: NSView? { popover.cardView }
    var rowCount: Int { rowViews.count }

    init(
        anchor: NSView, anchorToggles: Bool = false, highlightsFirstMatch: Bool = true, allowsEmpty: Bool = false,
        boundsView: NSView? = nil, boundsInset: CGFloat = 0, maxWidth: CGFloat? = nil, headerView: NSView? = nil,
        defaultHint: HintFooter.Hint? = nil
    ) {
        self.allowsEmpty = allowsEmpty
        self.defaultHint = defaultHint
        footer = defaultHint.map { HintFooter([$0], inset: ChromeMetrics.Spacing.s12) }
        suggestions = FieldSuggestions(highlightsFirstMatch: highlightsFirstMatch)
        popover = ListPopover(
            anchor: anchor, anchorToggles: anchorToggles, boundsView: boundsView, boundsInset: boundsInset,
            maxWidth: maxWidth, headerView: headerView, footerView: footer)
        popover.onSelfClose = { [weak self] in
            self?.suggestions.close()
            self?.rowViews = []
            self?.onSelfClose?()
        }
    }

    func setSections(_ sections: [FieldSuggestions.Section]) { suggestions.setSections(sections) }

    func query(_ text: String, openIfClosed: Bool = true) {
        suggestions.query(text)
        show(reload: true, openIfClosed: openIfClosed)
    }

    func keepsArrow(_ delta: Int, query text: String) -> Bool {
        guard suggestions.keepsArrow(delta, query: text) else { return false }
        show(reload: false, openIfClosed: true)
        return true
    }

    func reposition() {
        guard popover.isOpen else { return }
        popover.reposition()
    }

    func close() {
        suggestions.close()
        guard popover.isOpen else { return }
        popover.close()
        rowViews = []
    }

    func refit() {
        guard popover.isOpen else { return }
        popover.refit()
    }

    func reapplyTheme() {
        guard popover.isOpen else { return }
        popover.reapplyTheme()
        footer?.reapplyTheme()
        show(reload: true, openIfClosed: false)
    }

    private func highlightPointed(_ index: Int) {
        guard suggestions.point(at: index) else { return }
        for (position, row) in rowViews.enumerated() { row.isHighlighted = position == index }
        refreshFooter()
    }

    private func show(reload: Bool, openIfClosed: Bool) {
        guard allowsEmpty || suggestions.isOpen else { return close() }
        if !popover.isOpen {
            guard openIfClosed else { return }
            popover.open(rows: buildRows())
        } else if reload {
            popover.replace(rows: buildRows())
        }
        let highlighted = suggestions.highlighted
        if let highlighted, rowViews.indices.contains(highlighted) { popover.reveal(rowViews[highlighted]) }
        for (index, row) in rowViews.enumerated() { row.isHighlighted = index == highlighted }
        refreshFooter()
    }

    private func refreshFooter() {
        footer?.setHints([suggestions.highlightedSuggestion?.returnHint ?? defaultHint].compactMap { $0 })
    }

    private func buildRows() -> [ListPopover.Row] {
        rowViews = []
        var rows: [ListPopover.Row] = []
        for section in suggestions.shown {
            if let caption = section.caption {
                let gap = rows.isEmpty ? 0 : PaletteSectionHeader.sectionGap
                rows.append(
                    ListPopover.Row(
                        view: PaletteSectionHeader(title: caption), height: PaletteSectionHeader.height + gap))
            }
            for suggestion in section.suggestions {
                let index = rowViews.count
                let row = makeRow(suggestion)
                row.onPointerEnter = { [weak self] in self?.highlightPointed(index) }
                rowViews.append(row)
                let height = suggestion.row.subtitle == nil ? Self.rowHeight : row.fittingSize.height.rounded(.up)
                rows.append(ListPopover.Row(view: row, height: height))
            }
        }
        return rows
    }

    private func makeRow(_ suggestion: FieldSuggestions.Suggestion) -> ListRow {
        let mark = suggestion.trailingSymbol.map { TrailingMark(symbol: $0) }
        let row = ListRow(suggestion.row, accessories: [mark].compactMap { $0 }) { [weak self] in
            self?.onPick?(suggestion)
        }
        if let mark { row.centerOnTitleLine([mark.icon]) }
        let spoken = [suggestion.row.title, suggestion.row.subtitle, suggestion.returnHint?.label]
        row.setAccessibilityLabel(spoken.compactMap { $0 }.joined(separator: ", "))
        return row
    }
}

// The icon sits on its row's title line, so the row pins it rather than this slot.
private final class TrailingMark: NSView {
    let icon = NSImageView()

    init(symbol: String) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        icon.image = IconCatalog.image(symbol, pointSize: ChromeMetrics.Icon.xs, weight: .medium)
        icon.contentTintColor = Theme.current.chrome.ink(.muted)
        icon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(icon)
        NSLayoutConstraint.activate([
            icon.centerXAnchor.constraint(equalTo: centerXAnchor),
            widthAnchor.constraint(equalToConstant: ChromeMetrics.Icon.md),
            heightAnchor.constraint(equalToConstant: ChromeMetrics.Icon.md),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
