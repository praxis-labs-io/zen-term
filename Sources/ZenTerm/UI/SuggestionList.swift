import AppKit

/// A field's suggestions on screen. A `ListPopover`, not a `Dropdown`, so the field keeps first responder while the
/// list is up. Owners close it from `viewDidMoveToWindow`, as `ListPopover` asks.
final class SuggestionList {
    var onPick: ((FieldSuggestions.Suggestion) -> Void)?
    var onSelfClose: (() -> Void)?

    private(set) var suggestions: FieldSuggestions
    private let popover: ListPopover
    private let allowsEmpty: Bool
    private var rowViews: [ListRow] = []

    private static let rowHeight: CGFloat = ChromeMetrics.Height.control

    var isOpen: Bool { popover.isOpen }
    var pick: FieldSuggestions.Suggestion? { suggestions.pick }
    var cardFrame: NSRect? { popover.cardFrame }
    var cardView: NSView? { popover.cardView }
    var rowCount: Int { rowViews.count }

    init(
        anchor: NSView, anchorToggles: Bool = false, highlightsFirstMatch: Bool = true, allowsEmpty: Bool = false,
        boundsView: NSView? = nil, boundsInset: CGFloat = 0, maxWidth: CGFloat? = nil, headerView: NSView? = nil
    ) {
        self.allowsEmpty = allowsEmpty
        suggestions = FieldSuggestions(highlightsFirstMatch: highlightsFirstMatch)
        popover = ListPopover(
            anchor: anchor, anchorToggles: anchorToggles, boundsView: boundsView, boundsInset: boundsInset,
            maxWidth: maxWidth, headerView: headerView)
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
        show(reload: true, openIfClosed: false)
    }

    private func highlightPointed(_ index: Int) {
        guard suggestions.point(at: index) else { return }
        for (position, row) in rowViews.enumerated() { row.isHighlighted = position == index }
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
    }

    private func buildRows() -> [ListPopover.Row] {
        rowViews = []
        var rows: [ListPopover.Row] = []
        for section in suggestions.shown {
            if !rows.isEmpty { rows.append(.sectionDivider()) }
            if let caption = section.caption { rows.append(.header(caption)) }
            for suggestion in section.suggestions {
                let index = rowViews.count
                let row = ListRow(suggestion.row) { [weak self] in self?.onPick?(suggestion) }
                row.onPointerEnter = { [weak self] in self?.highlightPointed(index) }
                rowViews.append(row)
                rows.append(ListPopover.Row(view: row, height: Self.rowHeight))
            }
        }
        return rows
    }
}
