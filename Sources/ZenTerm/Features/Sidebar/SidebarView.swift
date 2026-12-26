import AppKit
import WorktreeKit

enum SidebarRowID: Hashable {
    case workspace(WorkspaceID)
    // Another machine's folder can share a path with one here.
    case ghost(String, machine: String? = nil)
}

enum SidebarFocusStop: Equatable {
    case row(SidebarRowID)
    case agent(SurfaceID)
    case updateCard
}

struct SidebarRowItem: Equatable {
    let id: SidebarRowID
    let variant: NavRow.Variant
    let name: String
    let detail: String?
    let number: Int?
    let isActive: Bool
    let makesWorktrees: Bool
    var agentState: AttentionTone?

    // Another machine's closed parent heads its worktrees, and this Mac cannot open it there.
    var isLabel: Bool {
        if case .ghost(_, machine: _?) = id { return true }
        return false
    }
}

final class SidebarView: NSView, ThemeReapplying {
    static let width: CGFloat = 240
    static let padding: CGFloat = ChromeMetrics.Spacing.s8
    static let captionHeight: CGFloat = ChromeMetrics.Height.control
    private static let captionInset: CGFloat = ChromeMetrics.Spacing.controlInset
    static let captionLeading = padding + captionInset
    // A machine's heading sits low in its slot, so it reads with the rows below it rather than the caption above.
    static let subheadingCenterY = captionHeight / 2 + subheadingGap
    // The gap sits inside the fold's clip, so a folded machine's caption stays tight on its row.
    static let subheadingGap = ChromeMetrics.Spacing.s4
    // Less the drop inside the first machine's slot, so the two captions' centers sit one caption height apart.
    static let nestedSectionsTop = captionHeight - subheadingGap
    // The sidebar and the panes start one window gutter down, so the strip centers on the pane headers' line.
    // Beside a tab bar at the top it centers on the tabs instead, and ends where the panes start.
    static var windowButtonCenterY: CGFloat {
        isBesideTabBar ? TabBarView.chipBandInset - ChromeMetrics.windowGutter : ModeChrome.headerCenterY
    }
    static var windowButtonStripHeight: CGFloat {
        isBesideTabBar ? TabBarView.height : windowButtonCenterY * 2
    }
    // The toggle takes the trailing column beside a tab bar at the top, and Settings sits before it.
    private static var settingsInset: CGFloat {
        trailingColumnInset + (isBesideTabBar ? SidebarFooter.buttonSize.width + SidebarFooter.spacing : 0)
    }
    private static var isBesideTabBar: Bool { GeneralConfig.current.tabBarPosition == .top }
    // The add and settings buttons center on the agent rows' state marks, so the right edge reads as one column.
    static let trailingColumnInset =
        padding + ChromeMetrics.Spacing.controlInset + AgentStateGlyph.size.width / 2
    // Without window buttons the caption centers on the first pane header's line, across the gap.
    private static let chromelessTop = ModeChrome.headerCenterY - captionHeight / 2
    private static let newWorktreeSize = NSSize(width: ChromeMetrics.Height.xs, height: ChromeMetrics.Height.xs)
    private static let sectionGap = ChromeMetrics.Spacing.navSectionGap
    private static let machineGap: CGFloat = ChromeMetrics.Spacing.s4
    // From where the rows fade out to what shows past them: the machine tiles above, the footer's glyphs below.
    static let scrollClearance: CGFloat = ChromeMetrics.Spacing.s12

    private var scrollTop: NSLayoutConstraint?
    private let addButton: IconButton
    private let sectionStack = NSStackView()
    private var sections: [SidebarMachineSection] = []
    private var addButtons: [String: IconButton] = [:]
    let machineViews = SidebarMachineViews()
    let settingsButton: IconButton
    private var hidesSettingsButton = false
    private var settingsCenter: NSLayoutConstraint?
    private var settingsTrailing: NSLayoutConstraint?
    private var rows: [SidebarRowID: NavRow] = [:]
    private var numbers: [SidebarRowID: Int] = [:]
    private var worktreeParents: Set<SidebarRowID> = []
    private var labels: Set<SidebarRowID> = []
    private var activeRow: SidebarRowID?
    private var hoverCovers = 0
    private weak var hoverExempt: NSView?
    let rowMenu = RowMenu()
    private let agentsCaption = SectionCaption("Agents")
    // Over the machine sections once there is more than one, so the top of the sidebar reads like the Agents section.
    private let workspacesCaption = SectionCaption(SidebarSectionItem.workspacesTitle)
    private var sectionsTop: NSLayoutConstraint?
    private var agentsTop: NSLayoutConstraint?
    let agentFilter = SidebarFilterMenu(accessibilityLabel: "Choose which agents to show")
    private let agentStack = NSStackView()
    private let scroll = FadingScrollView()
    private let content = FlippedView()
    private lazy var fillSlide = RowFillSlide(host: content)
    private lazy var listSlide = SidebarListSlide(content: content)
    private var contentEndsAtRows: NSLayoutConstraint?
    private var contentEndsAtAgents: NSLayoutConstraint?
    private var agentRows: [SurfaceID: SidebarAgentRow] = [:]
    private var agentSections: [String?: SidebarMachineSection] = [:]
    private var agentViews: [NSView] = []
    // Below the rows in the column, and the last stop the arrows reach from them.
    var updateCard: UpdateCardView? {
        didSet {
            updateCard?.onArrowUp = { [weak self] in self?.moveFocus(-1) }
            updateCard?.onEscape = { [weak self] in self?.onLeave?() }
            updateCard?.onFocusChanged = { [weak self] in self?.onFocusChanged?() }
        }
    }
    var onHoverCoverChanged: ((Bool) -> Void)?
    var onLeave: (() -> Void)?
    var onDragWorkspace: ((SidebarRowID, DragHandle.Phase, NSPoint) -> Void)?
    private let agentNote = EmptyStateLabel("")
    private let agentNoteRow = NSView()
    var onFocusChanged: (() -> Void)?
    var onJump: ((SurfaceID) -> Void)?
    var onCloseAgent: ((SurfaceID) -> Void)?
    var onFold: (_ key: String, _ folded: Bool) -> Void = { _, _ in }
    var onAgentFold: (_ key: String, _ folded: Bool) -> Void = { _, _ in }
    var onMachineAction: (MachineAction) -> Void = { _ in }
    var onAddOnMachine: (String) -> Void = { _ in }
    private let onActivate: (SidebarRowID) -> Void
    private let onNewWorktree: (SidebarRowID) -> Void
    private let onRenameWorkspace: (WorkspaceID) -> Void
    private let onCloseWorkspace: (WorkspaceID) -> Void

    init(
        onSettings: @escaping () -> Void, onActivate: @escaping (SidebarRowID) -> Void,
        onNewWorktree: @escaping (SidebarRowID) -> Void,
        onRenameWorkspace: @escaping (WorkspaceID) -> Void, onCloseWorkspace: @escaping (WorkspaceID) -> Void,
        onAdd: @escaping () -> Void
    ) {
        self.onActivate = onActivate
        self.onNewWorktree = onNewWorktree
        self.onRenameWorkspace = onRenameWorkspace
        self.onCloseWorkspace = onCloseWorkspace
        addButton = SidebarFooter.button("plus", "New workspace", .newWorkspace, onAdd)
        settingsButton = SidebarFooter.button("gearshape", "Settings", .openSettings, onSettings)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        sectionStack.orientation = .vertical
        sectionStack.alignment = .leading
        sectionStack.spacing = Self.machineGap
        sectionStack.translatesAutoresizingMaskIntoConstraints = false
        rowMenu.onOpenChanged = { [weak self] isOpen in
            self?.setHoverCovered(isOpen, exempting: isOpen ? self?.rowMenu.anchor : nil)
        }
        addSubview(machineViews)
        machineViews.translatesAutoresizingMaskIntoConstraints = false
        installScroll()
        addSubview(settingsButton)
        reapplyWindowButtonStrip()
        machineViews.onDown = { [weak self] in self?.moveFocus(1) }
        machineViews.onFocusChanged = { [weak self] in self?.onFocusChanged?() }
        content.addSubview(sectionStack)
        workspacesCaption.translatesAutoresizingMaskIntoConstraints = false
        workspacesCaption.isHidden = true
        content.addSubview(workspacesCaption)
        workspacesCaption.ink = .subtle
        agentsCaption.ink = .subtle
        installAgents()
        let settingsCenter = settingsButton.centerYAnchor.constraint(
            equalTo: topAnchor, constant: Self.windowButtonCenterY)
        self.settingsCenter = settingsCenter
        let settingsTrailing = settingsButton.centerXAnchor.constraint(
            equalTo: trailingAnchor, constant: -Self.settingsInset)
        self.settingsTrailing = settingsTrailing
        let sectionsTop = sectionStack.topAnchor.constraint(equalTo: content.topAnchor)
        self.sectionsTop = sectionsTop

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.width),
            sectionsTop,
            machineViews.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.padding),
            machineViews.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.padding),
            workspacesCaption.centerYAnchor.constraint(equalTo: content.topAnchor, constant: Self.captionHeight / 2),
            workspacesCaption.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: Self.captionLeading),
            sectionStack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            sectionStack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            settingsTrailing,
            settingsCenter,
        ])
        render([.thisMacAlone(rows: [])])
    }

    private func installScroll() {
        let clip = FlippedClipView()
        clip.drawsBackground = false
        clip.postsBoundsChangedNotifications = true
        scroll.contentView = clip
        scroll.documentView = content
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        clip.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshRowHover), name: NSView.boundsDidChangeNotification, object: clip)
        let scrollTop = machineViews.topAnchor.constraint(equalTo: topAnchor)
        self.scrollTop = scrollTop
        NSLayoutConstraint.activate([
            scrollTop,
            scroll.topAnchor.constraint(equalTo: machineViews.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.topAnchor.constraint(equalTo: clip.topAnchor),
            content.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: clip.trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func installAgents() {
        agentStack.orientation = .vertical
        agentStack.alignment = .centerX
        agentStack.spacing = 0
        agentStack.translatesAutoresizingMaskIntoConstraints = false
        agentsCaption.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(agentsCaption)
        content.addSubview(agentStack)
        content.addSubview(agentFilter.button)
        agentNoteRow.translatesAutoresizingMaskIntoConstraints = false
        agentNote.translatesAutoresizingMaskIntoConstraints = false
        agentNoteRow.addSubview(agentNote)
        contentEndsAtRows = content.bottomAnchor.constraint(equalTo: sectionStack.bottomAnchor)
        contentEndsAtAgents = content.bottomAnchor.constraint(equalTo: agentStack.bottomAnchor)
        let below = sectionStack.bottomAnchor
        let agentsTop = agentStack.topAnchor.constraint(equalTo: below)
        self.agentsTop = agentsTop
        NSLayoutConstraint.activate([
            agentsCaption.centerYAnchor.constraint(equalTo: below, constant: Self.sectionGap + Self.captionHeight / 2),
            agentsTop,
            agentsCaption.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: Self.captionLeading),
            agentStack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            agentStack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            agentFilter.button.centerXAnchor.constraint(
                equalTo: content.trailingAnchor, constant: -Self.trailingColumnInset),
            agentFilter.button.centerYAnchor.constraint(equalTo: agentsCaption.centerYAnchor),
            agentNoteRow.heightAnchor.constraint(equalToConstant: ChromeMetrics.Height.control),
            agentNote.leadingAnchor.constraint(
                equalTo: agentNoteRow.leadingAnchor, constant: ChromeMetrics.Spacing.controlInset),
            agentNote.trailingAnchor.constraint(
                lessThanOrEqualTo: agentNoteRow.trailingAnchor, constant: -ChromeMetrics.Spacing.controlInset),
            agentNote.centerYAnchor.constraint(equalTo: agentNoteRow.centerYAnchor),
        ])
        refreshSections()
    }

    func limitContent(above anchor: NSLayoutYAxisAnchor) {
        scroll.bottomAnchor.constraint(equalTo: anchor, constant: SidebarFooter.glyphInset - Self.scrollClearance)
            .isActive = true
    }

    private func refreshAgentsSection() {
        arrangeAgents()
        refreshSections()
    }

    // A hidden section takes its gap with it, so the content ends at the last visible one.
    private func refreshSections() {
        let showsAgents = !agentViews.isEmpty
        agentsCaption.isHidden = !showsAgents
        agentFilter.button.isHidden = !showsAgents
        if !showsAgents { agentFilter.close() }
        agentStack.isHidden = !showsAgents
        let (ending, starting) =
            showsAgents ? (contentEndsAtRows, contentEndsAtAgents) : (contentEndsAtAgents, contentEndsAtRows)
        ending?.isActive = false
        starting?.isActive = true
    }

    // Only ⌘⌃1…9 exist, so a row numbered past nine has no shortcut to show.
    private static func selectShortcut(_ number: Int?) -> String? {
        guard let number, number <= 9 else { return nil }
        return CommandCatalog.spec(for: .selectWorkspace(number)).shortcut
    }

    private func arrangeAgents() {
        let nested = agentViews.first is SidebarMachineSection
        agentsTop?.constant = Self.sectionGap + (nested ? Self.nestedSectionsTop : Self.captionHeight)
        for (index, view) in agentViews.enumerated() {
            place(view, at: index, in: agentStack, inset: view is SidebarMachineSection ? 0 : Self.padding)
        }
    }

    // `note` stands in for the rows when a filter leaves none, so the caption and its filter stay to undo it.
    func renderAgents(_ groups: [AgentGroups.Group], folded: Set<String> = [], note: String? = nil) {
        let items = groups.flatMap(\.items)
        let ids = Set(items.map(\.id))
        var removedFocusedRow = false
        for (id, row) in agentRows where !ids.contains(id) {
            removedFocusedRow = removedFocusedRow || KeyboardFocus.isFocused(row, in: window)
            if rowMenu.anchor === row { rowMenu.close() }
            row.removeFromSuperview()
            agentRows[id] = nil
        }
        let headed = Set(groups.filter { $0.heading != nil }.map(\.machine))
        for (machine, section) in agentSections where !headed.contains(machine) {
            section.removeFromSuperview()
            agentSections[machine] = nil
        }
        agentViews = groups.flatMap { group -> [NSView] in
            let rows = group.items.map { item in
                let row = agentRow(for: item.id)
                row.render(item)
                wireMenu(of: row, for: item.id)
                return row
            }
            guard let heading = group.heading else {
                for row in rows { row.isHidden = false }
                return rows
            }
            return [agentSection(for: group.machine, titled: heading, holding: rows, folded: folded)]
        }
        agentNote.stringValue = note ?? ""
        if note != nil {
            agentViews = [agentNoteRow]
        } else {
            agentNoteRow.removeFromSuperview()
        }
        refreshAgentsSection()
        for view in agentStack.arrangedSubviews {
            agentStack.setCustomSpacing(NSStackView.useDefaultSpacing, after: view)
        }
        for view in agentViews.dropLast() where view is SidebarMachineSection {
            agentStack.setCustomSpacing(Self.machineGap, after: view)
        }
        let foldedFocus = agentSections.values.contains { section in
            section.rows.contains { !section.shows($0) && KeyboardFocus.isFocused($0, in: window) }
        }
        if foldedFocus {
            window?.makeFirstResponder(nil)
            removedFocusedRow = true
        }
        refreshRowHover()
        if removedFocusedRow { onLeave?() }
    }

    private func agentSection(
        for machine: String?, titled title: String, holding rows: [SidebarAgentRow], folded: Set<String>
    ) -> SidebarMachineSection {
        let section = agentSections[machine] ?? SidebarMachineSection(machine: machine, addButton: nil)
        if agentSections[machine] == nil {
            section.isSubheading = true
            section.onFold = { [weak self] in self?.onAgentFold($0, $1) }
            agentSections[machine] = section
        }
        for (index, row) in rows.enumerated() { place(row, at: index, in: section.rowStack) }
        for stale in section.rows where !rows.contains(where: { $0 === stale }) { stale.removeFromSuperview() }
        let key = machine ?? SidebarFolds.thisMac
        section.apply(
            SidebarSectionItem(
                machine: machine, title: title, foldKey: key, isFolded: folded.contains(key), state: nil,
                addsWorkspace: false, notice: nil, action: nil, rows: []))
        return section
    }

    // Kept, so a row a filter brings back is marked without waiting on the window.
    private var shownAgent: SurfaceID?

    func markShownAgent(_ shown: SurfaceID?) {
        shownAgent = shown
        for (id, row) in agentRows { row.isShown = id == shown }
    }

    private func agentRow(for id: SurfaceID) -> SidebarAgentRow {
        if let row = agentRows[id] { return row }
        let row = SidebarAgentRow { [weak self] in self?.onJump?(id) }
        wire(row)
        row.onArrowUp = { [weak self, weak row] in self?.arrow(-1, on: row) }
        row.onArrowDown = { [weak self, weak row] in self?.arrow(1, on: row) }
        row.onReturn = { [weak self, weak row] in
            guard let self else { return }
            if self.isMenuOpen(on: row), self.rowMenu.chooseHighlighted() { return }
            self.rowMenu.close()
            self.onJump?(id)
        }
        fillSlide.adopt(row)
        row.isShown = id == shownAgent
        agentRows[id] = row
        return row
    }

    // A row with no menu keeps no handlers, so ⌃-click stays a plain click that jumps.
    private func wireMenu(of row: SidebarAgentRow, for id: SurfaceID) {
        guard row.canClose else {
            if isMenuOpen(on: row) { rowMenu.close() }
            row.onSpace = nil
            row.onSecondaryClick = nil
            return
        }
        row.onSpace = { [weak self, weak row] in
            guard let self, let row, !self.isMenuOpen(on: row) else { return }
            self.rowMenu.open(self.agentMenuItems(for: id), from: row, highlightingFirst: true)
        }
        row.onSecondaryClick = { [weak self, weak row] in
            guard let self, let row else { return }
            self.rowMenu.open(self.agentMenuItems(for: id), from: row)
        }
    }

    private func agentMenuItems(for id: SurfaceID) -> [[RowMenu.Item]] {
        [[RowMenu.Item(title: "Close", shortcut: nil) { [weak self] in self?.onCloseAgent?(id) }]]
    }

    private func wire(_ row: SidebarJumpRow) {
        row.onArrowUp = { [weak self] in self?.moveFocus(-1) }
        row.onArrowDown = { [weak self] in self?.moveFocus(1) }
        row.onEscape = { [weak self] in self?.onLeave?() }
        row.onFocusChanged = { [weak self] in self?.onFocusChanged?() }
    }

    func render(_ sectionItems: [SidebarSectionItem]) {
        let items = sectionItems.flatMap(\.rows)
        let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        var removedFocusedRow = false
        for (id, row) in rows where byID[id]?.variant != row.variant {
            removedFocusedRow = removedFocusedRow || row.isRenamingTitle || KeyboardFocus.isFocused(row, in: window)
            row.cancelRenamingTitle()
            if rowMenu.anchor === row { rowMenu.close() }
            row.removeFromSuperview()
            rows[id] = nil
        }
        numbers = byID.compactMapValues(\.number)
        worktreeParents = Set(items.filter(\.makesWorktrees).map(\.id))
        labels = Set(items.filter(\.isLabel).map(\.id))
        let previouslyActive = activeRow
        activeRow = items.first(where: \.isActive)?.id
        let foldedRows = Set(sectionItems.filter(\.isFolded).flatMap { $0.rows.map(\.id) })
        let crossesAFold = [previouslyActive, activeRow].contains {
            $0.map { foldedRows.contains($0) || !isShown($0) } ?? false
        }
        arrangeSections(sectionItems)
        let nested = sectionItems.count > 1
        workspacesCaption.isHidden = !nested
        sectionsTop?.constant = nested ? Self.nestedSectionsTop : 0
        for section in sections { section.isSubheading = nested }
        let apply = { [self] in
            for sectionItem in sectionItems {
                guard let section = sections.first(where: { $0.machine == sectionItem.machine }) else { continue }
                for (index, item) in sectionItem.rows.enumerated() {
                    let row = self.row(for: item)
                    place(row, at: index, in: section.rowStack)
                    row.setTitle(item.name)
                    row.setDetail(item.detail)
                    row.setAgentState(item.agentState)
                    row.isCurrent = item.isActive
                    setNewWorktreeButton(on: row, for: item)
                }
                section.apply(sectionItem)
            }
        }
        if crossesAFold { fillSlide.placeInPlace(apply) } else { apply() }
        if let renamingRow, !isShown(renamingRow) {
            cancelRename()
            removedFocusedRow = true
        }
        if activeRow != previouslyActive { revealActiveRow() }
        let foldedFocus = sections.contains { section in
            section.rows.contains { !section.shows($0) && KeyboardFocus.isFocused($0, in: window) }
        }
        if foldedFocus {
            window?.makeFirstResponder(nil)
            removedFocusedRow = true
        }
        refreshRowHover()
        if removedFocusedRow { onLeave?() }
    }

    // The machine tiles hold still, and the list under them moves the way the tiles run.
    func slidingList(forward: Bool, _ change: () -> Void) {
        let picture = listSlide.capture()
        guard let picture else { return change() }
        fillSlide.placeInPlace(change)
        layoutSubtreeIfNeeded()
        listSlide.play(picture, forward: forward)
    }

    private func arrangeSections(_ items: [SidebarSectionItem]) {
        let machines = items.map(\.machine)
        for section in sections where !machines.contains(section.machine) {
            section.removeFromSuperview()
            section.machine.map { addButtons[$0] = nil }
        }
        sections = items.map { item in
            sections.first { $0.machine == item.machine } ?? makeSection(for: item.machine)
        }
        for item in items { item.machine.map { addButtons[$0]?.setLabel("New workspace on \(item.title)") } }
        for (index, section) in sections.enumerated() { place(section, at: index, in: sectionStack) }
    }

    // `arrangeSections` labels the +, so a rename relabels it and the section keeps its rows and their focus.
    private func makeSection(for machine: String?) -> SidebarMachineSection {
        let add = machine.map { id in
            IconButton(symbol: "plus", size: SidebarFooter.buttonSize, accessibilityLabel: "") { [weak self] in
                self?.onAddOnMachine(id)
            }
        }
        if let machine, let add { addButtons[machine] = add }
        let section = SidebarMachineSection(machine: machine, addButton: add ?? addButton)
        section.onFold = { [weak self] in self?.onFold($0, $1) }
        section.onAction = { [weak self] in self?.onMachineAction($0) }
        return section
    }

    // A view moving between stacks leaves its width pin behind with the stack it left, so a moved view takes a new one.
    private func place(_ view: NSView, at index: Int, in stack: NSStackView, inset: CGFloat = 0) {
        guard stack.arrangedSubviews.firstIndex(of: view) != index else { return }
        if view.superview !== stack { view.removeFromSuperview() } else { stack.removeArrangedSubview(view) }
        let isNew = view.superview == nil
        stack.insertArrangedSubview(view, at: min(index, stack.arrangedSubviews.count))
        if isNew { view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -inset - inset).isActive = true }
    }

    // The keyboard scrolls to the row it focuses, and that wins while the sidebar holds focus.
    private func revealActiveRow() {
        guard !hasFocus, let id = activeRow, isShown(id), let row = rows[id] else { return }
        layoutSubtreeIfNeeded()
        scroll.reveal(row)
    }

    private func row(for item: SidebarRowItem) -> NavRow {
        if let row = rows[item.id] { return row }
        let id = item.id
        let row = NavRow(title: item.name, variant: item.variant, focusesOnClick: false) {
            [weak self] in if self?.labels.contains(id) == false { self?.onActivate(id) }
        }
        row.dragHandle.onDrag = { [weak self, weak row] phase, point in
            if phase == .began { row?.abandonPress() }
            self?.onDragWorkspace?(id, phase, point)
        }
        if case .workspace = id {
            row.tooltip = TooltipHost(label: "Switch workspace") { [weak self] in
                Self.selectShortcut(self?.numbers[id])
            }
        }
        row.onArrowUp = { [weak self, weak row] in self?.arrow(-1, on: row) }
        row.onArrowDown = { [weak self, weak row] in self?.arrow(1, on: row) }
        row.onFocusChanged = { [weak self] in self?.onFocusChanged?() }
        row.onReturn = { [weak self, weak row] in
            guard let self else { return }
            if self.isMenuOpen(on: row), self.rowMenu.chooseHighlighted() { return }
            self.rowMenu.close()
            self.onActivate(id)
        }
        row.onSpace = { [weak self, weak row] in
            guard let self, let row, !self.isMenuOpen(on: row) else { return }
            self.rowMenu.open(self.menuItems(for: id), from: row, highlightingFirst: true)
        }
        row.onEscape = { [weak self] in self?.onLeave?() }
        row.onSecondaryClick = { [weak self, weak row] in
            guard let self, let row else { return }
            self.rowMenu.open(self.menuItems(for: id), from: row)
        }
        fillSlide.adopt(row)
        rows[item.id] = row
        return row
    }

    // The one place hover is settled, so a row built while a cover is up starts suppressed like the rest.
    @objc private func refreshRowHover() {
        machineViews.suppressHover(hoverCovers > 0)
        for row in hoverRows {
            let isLabel = rows.first { $0.value === row }.map { labels.contains($0.key) } ?? false
            row.setHoverSuppressed(isLabel || (hoverCovers > 0 && row !== hoverExempt))
            row.refreshHover()
        }
    }

    func setHoverCovered(_ covered: Bool, exempting exempt: NSView? = nil) {
        let wasCovered = hoverCovers > 0
        hoverCovers = max(0, hoverCovers + (covered ? 1 : -1))
        hoverExempt = covered ? exempt : nil
        refreshRowHover()
        if wasCovered != (hoverCovers > 0) { onHoverCoverChanged?(hoverCovers > 0) }
    }

    var isHoverCovered: Bool { hoverCovers > 0 }

    private var hoverRows: [any HoverSuppressing] {
        Array(rows.values) + Array(agentRows.values)
    }

    private func setNewWorktreeButton(on row: NavRow, for item: SidebarRowItem) {
        guard item.makesWorktrees else { return row.setHoverAccessory(nil) }
        let id = item.id
        guard row.hoverAccessory == nil else { return }
        row.setHoverAccessory(
            IconButton(
                symbol: "plus", size: Self.newWorktreeSize, pointSize: ChromeMetrics.Icon.sm,
                accessibilityLabel: "New worktree",
                shortcut: { CommandCatalog.spec(for: .createWorktree).shortcut }
            ) { [weak self] in self?.onNewWorktree(id) })
    }

    func menuItems(for row: SidebarRowID) -> [[RowMenu.Item]] {
        let create = RowMenu.Item(title: "New Worktree…", shortcut: .command(.createWorktree)) { [weak self] in
            self?.onNewWorktree(row)
        }
        let creates = worktreeParents.contains(row) ? [create] : []
        guard case .workspace(let id) = row else { return [creates] }
        let rename = RowMenu.Item(
            title: "Rename Workspace…", shortcut: row == activeRow ? .command(.renameWorkspace) : nil
        ) { [weak self] in
            self?.onRenameWorkspace(id)
        }
        let close = RowMenu.Item(
            title: "Close Workspace", shortcut: row == activeRow ? .command(.closeWorkspace) : nil
        ) { [weak self] in
            self?.onCloseWorkspace(id)
        }
        return [creates + [rename, close]]
    }

    override func viewDidHide() {
        super.viewDidHide()
        rowMenu.close()
        cancelRename()
    }

    private func isMenuOpen(on row: ListRow?) -> Bool { rowMenu.isOpen && row != nil && rowMenu.anchor === row }

    private func arrow(_ delta: Int, on row: ListRow?) {
        if isMenuOpen(on: row) { rowMenu.moveHighlight(delta) } else { moveFocus(delta) }
    }

    private var renamingRow: SidebarRowID?

    func beginRename(_ id: SidebarRowID, placeholder: String, onSubmit: @escaping (String) -> Void) {
        guard isShown(id), let row = rows[id] else { return }
        if renamingRow != id { cancelRename() }
        layoutSubtreeIfNeeded()
        scroll.reveal(row)
        renamingRow = id
        row.beginRenamingTitle(placeholder: placeholder) { [weak self] name, refocus in
            guard let self else { return }
            self.renamingRow = nil
            if let name { onSubmit(name) }
            if refocus { self.focusRow(id) }
            self.onFocusChanged?()
        }
        onFocusChanged?()
    }

    func cancelRename() { renamingRow.flatMap { rows[$0] }?.cancelRenamingTitle() }

    var hasFocus: Bool {
        renamingRow != nil || updateCard?.holdsKeyboardFocus == true
            || focusStops.contains { KeyboardFocus.isFocused($0, in: window) }
    }

    var agentsSectionHasFocus: Bool {
        orderedAgentRows.contains { KeyboardFocus.isFocused($0, in: window) }
    }

    func isShown(_ id: SidebarRowID) -> Bool {
        guard let row = rows[id] else { return false }
        return sections.contains { $0.rows.contains(row) && $0.shows(row) }
    }

    var focusedRow: SidebarRowID? { rows.first { KeyboardFocus.isFocused($0.value, in: window) }?.key }

    var focusedStop: SidebarFocusStop? {
        if let id = focusedRow { return .row(id) }
        if updateCard?.holdsKeyboardFocus == true { return .updateCard }
        return agentRows.first { KeyboardFocus.isFocused($0.value, in: window) }.map { .agent($0.key) }
    }

    @discardableResult
    func focusStop(_ stop: SidebarFocusStop) -> Bool {
        switch stop {
        case .row(let id): return focusRow(id)
        case .agent(let id):
            guard let row = agentRows[id], orderedAgentRows.contains(row) else { return false }
            row.takeKeyboardFocus()
            scroll.reveal(row)
            return true
        case .updateCard:
            updateCard?.takeKeyboardFocus()
            return updateCard != nil
        }
    }

    @discardableResult
    func focusRow(_ id: SidebarRowID) -> Bool {
        guard isShown(id), !labels.contains(id), let row = rows[id] else { return false }
        row.takeKeyboardFocus()
        scroll.reveal(row)
        return true
    }

    private func moveFocus(_ delta: Int) {
        let stops = focusStops
        let onCard = updateCard?.holdsKeyboardFocus == true
        let current = onCard ? stops.count : stops.firstIndex { KeyboardFocus.isFocused($0, in: window) }
        let count = stops.count + (updateCard == nil ? 0 : 1)
        guard let next = KeyboardFocus.step(from: current, delta: delta, count: count) else { return }
        if next == stops.count {
            updateCard?.takeKeyboardFocus()
            return
        }
        if let row = stops[next] as? ListRow {
            row.takeKeyboardFocus()
            scroll.reveal(row)
        } else {
            window?.makeFirstResponder(stops[next])
        }
    }

    private var focusStops: [NSView] {
        var stops: [NSView] = orderedRows.filter { row in !labels.contains { rows[$0] === row } } + orderedAgentRows
        if let tile = machineViews.focusStop { stops.insert(tile, at: 0) }
        return stops
    }

    func floatHome(for surface: SurfaceID) -> NSView? {
        guard let row = agentRows[surface], orderedAgentRows.contains(row) else { return nil }
        if let section = agentSections.values.first(where: { row.superview === $0.rowStack }),
            !section.holdsVisibleFlightHomes
        {
            return nil
        }
        return row
    }

    private var orderedAgentRows: [SidebarAgentRow] {
        agentStack.arrangedSubviews.flatMap { view -> [SidebarAgentRow] in
            guard let section = view as? SidebarMachineSection else {
                return (view as? SidebarAgentRow).map { [$0] } ?? []
            }
            return section.rows.filter(section.shows).compactMap { $0 as? SidebarAgentRow }
        }
    }

    override func keyDown(with event: NSEvent) {
        switch KeyboardFocus.key(for: event) {
        case .escape where machineViews.focused != nil: onLeave?()
        case .left, .right, .tab: return
        default: super.keyDown(with: event)
        }
    }

    // The rows on screen or scrolled off it, top first, and the area they show in.
    func rowFrames(in view: NSView) -> [(id: SidebarRowID, frame: CGRect)] {
        orderedRows.compactMap { row in
            rows.first { $0.value === row }.map { ($0.key, PaneGeometry.flipped(row, in: view)) }
        }
    }

    func rowArea(in view: NSView) -> CGRect { PaneGeometry.flipped(scroll, in: view) }

    func carried(_ id: SidebarRowID) -> DragTooltip? {
        guard let content = rows[id]?.content else { return nil }
        guard case .process(let process, _)? = content.leading else {
            return DragTooltip(process: nil, title: content.title)
        }
        return DragTooltip(process: process, title: content.title)
    }

    private var orderedRows: [NavRow] {
        sections.flatMap { section in section.rows.filter(section.shows).compactMap { $0 as? NavRow } }
    }

    func reapplyTheme() {
        rowMenu.close()
    }

    // The window's buttons sit over this strip, above the scroll area, so the rows scroll beneath them.
    func reapplyWindowButtonStrip() {
        settingsCenter?.constant = Self.windowButtonCenterY
        settingsTrailing?.constant = -Self.settingsInset
        scrollTop?.constant =
            GeneralConfig.current.showsWindowButtons ? Self.windowButtonStripHeight : Self.chromelessTop
        refreshSettingsButton()
    }

    // The sidebar's toggle, while the tab bar at the top moves it out of the footer.
    func addToWindowButtonStrip(_ toggle: IconButton) -> [NSLayoutConstraint] {
        addSubview(toggle)
        return [
            toggle.centerXAnchor.constraint(equalTo: trailingAnchor, constant: -Self.trailingColumnInset),
            toggle.centerYAnchor.constraint(equalTo: settingsButton.centerYAnchor),
        ]
    }

    func setSettingsButtonHidden(_ hidden: Bool) {
        hidesSettingsButton = hidden
        refreshSettingsButton()
    }

    func setSettingsOpen(_ open: Bool) { settingsButton.isActive = open }

    private func refreshSettingsButton() {
        settingsButton.isHidden = hidesSettingsButton || !GeneralConfig.current.showsWindowButtons
    }

    var addButtonForTesting: IconButton { addButton }

    var sectionsForTesting: [SidebarMachineSection] { sections }

    var rowsForTesting: [NavRow] { orderedRows }

    var agentRowsForTesting: [SidebarAgentRow] { orderedAgentRows }

    var agentMachineSectionsForTesting: [SidebarMachineSection] {
        agentStack.arrangedSubviews.compactMap { $0 as? SidebarMachineSection }
    }
}
