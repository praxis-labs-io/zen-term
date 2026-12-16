import AppKit

final class RowMenu {
    struct Item {
        enum Shortcut: Equatable {
            case command(KeyInterceptor.ReservedChord)
            case returnKey
            case tab
        }

        let title: String
        let shortcut: Shortcut?
        var isDestructive = false
        let run: () -> Void
    }

    static let returnKey = "⏎"
    static let tabKey = "⇥"
    private static let rowHeight: CGFloat = ChromeMetrics.Height.control

    static func content(_ item: Item) -> ListRow.Content {
        let shortcut =
            switch item.shortcut {
            case .command(let chord): CommandCatalog.spec(for: chord).shortcut
            case .returnKey: returnKey
            case .tab: tabKey
            case nil: ""
            }
        return ListRow.Content(
            title: item.title, trailing: shortcut.isEmpty ? nil : .keycap(shortcut), isDestructive: item.isDestructive)
    }

    private var popover: ListPopover?
    private(set) weak var anchor: NSView?
    private var itemViews: [ListRow] = []
    private var highlighted: Int?

    var isOpen: Bool { popover?.isOpen == true }

    var onOpenChanged: ((Bool) -> Void)?
    // Not `isOpen`: ListPopover's own close clears the card before calling back, so by then the menu reads shut.
    private var hasIssuedCover = false

    func open(
        _ groups: [[Item]], titled title: String? = nil, from anchor: NSView,
        placement: ListPopover.Placement = .besideAnchor, highlightingFirst: Bool = false
    ) {
        close()
        let groups = groups.filter { !$0.isEmpty }
        guard !groups.isEmpty, anchor.window != nil else { return }
        let popover = ListPopover(anchor: anchor, placement: placement)
        popover.onSelfClose = { [weak self] in self?.close() }
        var rows = title.map { [ListPopover.Row.header($0)] } ?? []
        for (index, group) in groups.enumerated() {
            if index > 0 { rows.append(.separator()) }
            let views = group.map { item in
                ListRow(Self.content(item)) { [weak self] in
                    self?.close()
                    item.run()
                }
            }
            for (offset, view) in views.enumerated() {
                let index = itemViews.count + offset
                view.onPointerEnter = { [weak self] in self?.highlight(index) }
            }
            itemViews += views
            rows += views.map { ListPopover.Row(view: $0, height: Self.rowHeight) }
        }
        popover.open(rows: rows)
        self.popover = popover
        self.anchor = anchor
        hasIssuedCover = true
        onOpenChanged?(true)
        if highlightingFirst { moveHighlight(1) }
    }

    func close() {
        let hadCover = hasIssuedCover
        hasIssuedCover = false
        defer { if hadCover { onOpenChanged?(false) } }
        popover?.close()
        popover = nil
        anchor = nil
        itemViews = []
        highlighted = nil
    }

    func reposition() { popover?.reposition() }

    func moveHighlight(_ delta: Int) {
        guard isOpen, let next = KeyboardFocus.step(from: highlighted, delta: delta, count: itemViews.count)
        else { return }
        highlight(next)
    }

    var highlightedTitle: String? { highlighted.map { itemViews[$0].title } }

    func highlight(titled title: String) {
        itemViews.firstIndex { $0.title == title }.map(highlight)
    }

    private func highlight(_ index: Int) {
        guard isOpen, itemViews.indices.contains(index) else { return }
        highlighted = index
        for (position, row) in itemViews.enumerated() { row.isHighlighted = position == index }
    }

    func chooseHighlighted() -> Bool {
        guard isOpen, let highlighted, itemViews.indices.contains(highlighted) else { return false }
        itemViews[highlighted].onChoose()
        return true
    }
}
