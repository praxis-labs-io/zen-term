import AppKit

// Leads the tab bar with the active workspace's name while the sidebar is collapsed, and switches from a list of the sidebar's rows.
final class CollapsedSidebarLead: PopoverPicker {
    static let tabGap: CGFloat = ChromeMetrics.Spacing.s4

    private enum Item: Equatable {
        enum Key: Equatable {
            case row(SidebarRowID)
            case host(SSHHostID)
        }

        case row(SidebarRowItem)
        case host(SidebarHostItem)

        var key: Key {
            switch self {
            case .row(let row): return .row(row.id)
            case .host(let host): return .host(host.id)
            }
        }

        var title: String {
            switch self {
            case .row(let row): return row.name
            case .host(let host): return host.name
            }
        }

        var isCurrent: Bool {
            switch self {
            case .row(let row): return row.isActive
            case .host(let host): return host.isActive
            }
        }

        var isNested: Bool {
            guard case .row(let row) = self, case .nested = row.variant else { return false }
            return true
        }
    }

    var onActivate: (SidebarRowID) -> Void = { _ in }
    var onActivateHost: (SSHHostID) -> Void = { _ in }
    var onListOpened: () -> Void = {}
    var onListClosed: () -> Void = {}

    private var workspaceName = ""
    private var worktreeName: String?
    private var items: [Item] = []
    private var matches: Set<Int> = []
    private var rowViews: [(index: Int, row: ListRow)] = []
    private let tooltip = TooltipHost(label: "Switch workspace")

    init() {
        super.init(style: .plain, maxListWidth: SidebarView.width)
        layer?.masksToBounds = true
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.widthAnchor.constraint(lessThanOrEqualToConstant: TabChip.maxChipWidth).isActive = true
        setAccessibilityRole(.popUpButton)
        setAccessibilityLabel(tooltip.label)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // Measured at rest: an open list drops the colon, and a render while it is open would narrow the box.
    var contentWidth: CGFloat {
        let resting = NSTextField(
            labelWithAttributedString: styledTitle(isEditing: false, isEmphasized: false) ?? NSAttributedString())
        return min(resting.intrinsicContentSize.width, TabChip.maxChipWidth) + Self.plainBleed * 2
    }

    func setWorkspaceName(_ name: String, worktree: String? = nil) {
        workspaceName = name
        worktreeName = worktree
        title = worktree.map { "\(name) / \($0)" } ?? name
        setAccessibilityValue(title)
    }

    func setItems(rows: [SidebarRowItem], hosts: [SidebarHostItem]) {
        let next = rows.map(Item.row) + hosts.filter(\.status.isNavigable).map(Item.host)
        guard next != items else { return }
        let kept = items.indices.contains(highlighted) ? items[highlighted].key : nil
        items = next
        reloadOpenList(keeping: kept.flatMap { key in items.firstIndex { $0.key == key } })
    }

    override func styledTitle(isEditing: Bool, isEmphasized: Bool) -> NSAttributedString? {
        let chrome = Theme.current.chrome
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        func run(_ text: String, _ ink: ChromeTheme.InkLevel) -> NSAttributedString {
            NSAttributedString(
                string: text,
                attributes: [
                    .font: TabChip.chipFont, .kern: TabChip.titleKern, .foregroundColor: chrome.ink(ink),
                    .paragraphStyle: paragraph,
                ])
        }
        let nameInk: ChromeTheme.InkLevel = isEditing ? .muted : isEmphasized ? .normal : .muted
        let worktreeInk: ChromeTheme.InkLevel = isEditing ? .muted : isEmphasized ? .normal : .subtle
        let label = NSMutableAttributedString(attributedString: run(workspaceName, nameInk))
        if let worktreeName {
            label.append(run(" / ", isEditing ? .muted : .faint))
            label.append(run(worktreeName, worktreeInk))
        }
        let shown = NSMutableAttributedString(attributedString: Self.fitted(label))
        if !isEditing { shown.append(run(":", worktreeName == nil ? nameInk : worktreeInk)) }
        return shown
    }

    // Cut by count, one short for the colon: AppKit's tail truncation stops short of the width and widens the gap.
    private static let maxCharacters: Int = {
        let cell = NSAttributedString(
            string: "0", attributes: [.font: TabChip.chipFont, .kern: TabChip.titleKern]
        ).size().width
        return Int(TabChip.maxChipWidth / cell) - 1
    }()

    private static func fitted(_ label: NSAttributedString) -> NSAttributedString {
        let text = label.string
        guard text.count > maxCharacters else { return label }
        let kept = NSRange(text.startIndex..<text.index(text.startIndex, offsetBy: maxCharacters - 1), in: text)
        let fitted = NSMutableAttributedString(attributedString: label.attributedSubstring(from: kept))
        fitted.append(
            NSAttributedString(string: "…", attributes: label.attributes(at: kept.length - 1, effectiveRange: nil)))
        return fitted
    }

    override func mouseDown(with event: NSEvent) {
        tooltip.hide(from: self)
        super.mouseDown(with: event)
    }

    override func hoverDidChange() {
        super.hoverDidChange()
        if !showsHover { tooltip.hide(from: self) }
    }

    override func pointerDidArrive() {
        guard !isPopoverOpen else { return }
        tooltip.show(from: self)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { tooltip.hide(from: self) }
    }

    override func itemTitles() -> [String] { items.map(\.title) }

    override func openingHighlight() -> Int { items.firstIndex(where: \.isCurrent) ?? 0 }

    override func filteredHighlight() -> Int {
        let matched = visible.filter(matches.contains)
        return matched.first { !items[$0].isCurrent } ?? matched.first ?? highlighted
    }

    override func highlightFits(_ index: Int) -> Bool { matches.contains(index) }

    // Matches keep the sidebar's order, and a matching worktree keeps its workspace above it.
    override func arrangeMatches(_ ranked: [Int]) -> [Int] {
        matches = Set(ranked)
        var kept = matches
        for index in ranked where items[index].isNested {
            if let parent = items[..<index].lastIndex(where: { !$0.isNested }) { kept.insert(parent) }
        }
        return kept.sorted()
    }

    override func pick(_ index: Int) {
        let item = items[index]
        closeList()
        switch item {
        case .row(let row): onActivate(row.id)
        case .host(let host): onActivateHost(host.id)
        }
    }

    override func listDidOpen() { onListOpened() }

    override func listDidClose() {
        rowViews = []
        onListClosed()
    }

    override func highlightedRow() -> NSView? { rowViews.first { $0.index == highlighted }?.row }

    override func renderRows() {
        for (index, row) in rowViews { row.isHighlighted = index == highlighted }
    }

    override func itemRows() -> [ListPopover.Row] {
        rowViews = []
        var lines: [ListPopover.Row] = []
        var listsHosts = false
        for index in visible {
            let item = items[index]
            if case .host = item, query.isEmpty, !listsHosts {
                lines.append(.header(SidebarView.hostsTitle))
                listsHosts = true
            }
            let row = ListRow(Self.content(of: item)) { [weak self] in self?.pick(index) }
            row.setAccessibilityValue(Self.spokenValue(of: item))
            row.onPointerEnter = { [weak self] in self?.highlightPointed(index) }
            rowViews.append((index, row))
            lines.append(ListPopover.Row(view: row, height: Self.rowHeight))
        }
        return lines
    }

    override func noMatchesText() -> String { "No open workspace matches" }

    private static func content(of item: Item) -> ListRow.Content {
        let current = item.isCurrent ? RepoPickerOverlay.State.current.rawValue : nil
        switch item {
        case .row(let row):
            var ink = ChromeTheme.InkLevel.normal
            if case .faint = row.variant { ink = .faint }
            var content = row.variant.content(title: row.name, ink: ink)
            content.titleSuffix = current
            return content
        case .host(let host):
            var content = NavRow.Variant.leading(host.status.chip).content(title: host.name, ink: .normal)
            content.titleSuffix = current
            return content
        }
    }

    private static func spokenValue(of item: Item) -> String? {
        let current = item.isCurrent ? RepoPickerOverlay.State.current.rawValue : nil
        guard case .host(let host) = item else { return current }
        return [host.status.word, current].compactMap { $0 }.joined(separator: ", ")
    }

    var workspaceNameForTesting: String { titleLabel.stringValue }
    var workspaceNameLabelForTesting: NSView { titleLabel }
    var rowViewsForTesting: [ListRow] { rowViews.map(\.row) }
    var highlightedTitleForTesting: String? { rowViews.first { $0.index == highlighted }?.row.title }
}
