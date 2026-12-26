import AppKit

// Leads the tab bar with the active workspace's name while the sidebar is collapsed, and switches from a list of the sidebar's rows.
final class CollapsedSidebarLead: PopoverPicker {
    static let tabGap: CGFloat = ChromeMetrics.Spacing.s4

    var onActivate: (SidebarRowID) -> Void = { _ in }
    var onRowAction: (SidebarRowAction, SidebarRowID) -> Void = { _, _ in }
    var onListOpened: () -> Void = {}
    var onListClosed: () -> Void = {}

    private var workspaceName = ""
    private var worktreeName: String?
    private var leadsTabs = true
    private var items: [SidebarRowItem] = []
    private var headings: [Int: String] = [:]
    private var rowViews: [(index: Int, row: ListRow)] = []
    private let rowMenu = RowMenu()
    private let tooltip = TooltipHost(label: "Switch workspace")

    init() {
        super.init(style: .plain, maxListWidth: SidebarView.width)
        layer?.masksToBounds = true
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.widthAnchor.constraint(lessThanOrEqualToConstant: TabChip.maxChipWidth).isActive = true
        setAccessibilityRole(.popUpButton)
        setAccessibilityLabel(tooltip.label)
        onSecondaryClick = { [weak self] _ in self?.openMenu() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // Measured at rest: an open list drops the colon, and a render while it is open would narrow the box.
    var contentWidth: CGFloat {
        let resting = NSTextField(
            labelWithAttributedString: styledTitle(isEditing: false, isEmphasized: false) ?? NSAttributedString())
        return min(resting.intrinsicContentSize.width, TabChip.maxChipWidth) + Self.plainBleed * 2
    }

    func setMachineName(_ name: String) { setName(name, worktree: nil, leadsTabs: false) }

    func setWorkspaceName(_ name: String, worktree: String? = nil) {
        setName(name, worktree: worktree, leadsTabs: true)
    }

    private func setName(_ name: String, worktree: String?, leadsTabs: Bool) {
        workspaceName = name
        worktreeName = worktree
        self.leadsTabs = leadsTabs
        title = worktree.map { "\(name) / \($0)" } ?? name
        setAccessibilityValue(title)
    }

    // The list shows no agent state, so a change in one never rebuilds it while it is open.
    func setItems(_ rows: [SidebarRowItem], headings: [Int: String] = [:]) {
        let rows = rows.map { row in
            var stateless = row
            stateless.agentState = nil
            return stateless
        }
        guard rows != items || headings != self.headings else { return }
        let kept = items.indices.contains(list.highlighted) ? items[list.highlighted].id : nil
        items = rows
        self.headings = headings
        reloadOpenList(keeping: kept.flatMap { id in items.firstIndex { $0.id == id } })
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
        if !isEditing, leadsTabs { shown.append(run(":", worktreeName == nil ? nameInk : worktreeInk)) }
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

    var isListOrMenuOpen: Bool { isPopoverOpen || rowMenu.isOpen }

    var menuItems: [[RowMenu.Item]] {
        items.first(where: \.isActive)?.menuItems { [weak self] in self?.onRowAction($0, $1) } ?? []
    }

    private func openMenu() {
        tooltip.dismiss()
        rowMenu.open(menuItems, from: self)
    }

    override func closeList() {
        rowMenu.close()
        super.closeList()
    }

    override func mouseDown(with event: NSEvent) {
        tooltip.dismiss()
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

    // Matches keep the sidebar's order, and a matching worktree keeps its workspace above it.
    override func listCatalog() -> PickerList.Catalog {
        var parents: [Int: Int] = [:]
        var parent: Int?
        for (index, item) in items.enumerated() {
            guard case .nested = item.variant else {
                parent = index
                continue
            }
            parents[index] = parent
        }
        let current = items.firstIndex(where: \.isActive)
        return PickerList.Catalog(
            titles: items.map(\.name), opening: current ?? 0, current: current, keepsRestingOrder: true,
            parents: parents)
    }

    override func pick(_ index: Int) {
        let item = items[index]
        closeList()
        onActivate(item.id)
    }

    override func listDidOpen() { onListOpened() }

    override func listDidClose() {
        rowViews = []
        onListClosed()
    }

    override func highlightedRow() -> NSView? { rowViews.first { $0.index == list.highlighted }?.row }

    override func renderRows() {
        for (index, row) in rowViews { row.isHighlighted = index == list.highlighted }
    }

    override func itemRows() -> [ListPopover.Row] {
        rowViews = []
        var lines: [ListPopover.Row] = []
        let captions = captions(visible: list.visible)
        for index in list.visible {
            if let caption = captions[index] {
                let gap = lines.isEmpty ? 0 : PaletteSectionHeader.sectionGap
                lines.append(
                    ListPopover.Row(
                        view: PaletteSectionHeader(title: caption), height: PaletteSectionHeader.height + gap))
            }
            let item = items[index]
            let row = ListRow(Self.content(of: item)) { [weak self] in self?.pick(index) }
            row.setAccessibilityValue(item.isActive ? WorkspacePickerList.State.current.rawValue : nil)
            row.onPointerEnter = { [weak self] in self?.highlightPointed(index) }
            rowViews.append((index, row))
            lines.append(ListPopover.Row(view: row, height: Self.rowHeight))
        }
        return lines
    }

    func captions(visible: [Int]) -> [Int: String] {
        var captions: [Int: String] = [:]
        var captioned: Int?
        for index in visible {
            guard let start = headings.keys.filter({ $0 <= index }).max(), start != captioned else { continue }
            captioned = start
            captions[index] = headings[start]
        }
        return captions
    }

    override func noMatchesText() -> String { "No open workspace matches" }

    private static func content(of row: SidebarRowItem) -> ListRow.Content {
        var ink = ChromeTheme.InkLevel.normal
        if case .faint = row.variant { ink = .faint }
        var content = row.variant.content(title: row.name, ink: ink)
        content.titleSuffix = row.isActive ? WorkspacePickerList.State.current.rawValue : nil
        return content
    }

    var itemsForTesting: [SidebarRowItem] { items }
}
