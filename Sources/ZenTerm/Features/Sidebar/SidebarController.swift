import AppKit
import TerminalKit

// Docks and collapses one window's sidebar, and owns the edges the canvas, tool floats and tab bar start from.
@MainActor
final class SidebarController {
    private static var lastChoiceIsDocked = true

    private static let leadNameGap: CGFloat = ChromeMetrics.Spacing.s6
    private static var leadInsetBesideToggle: CGFloat {
        SidebarFooter.toggleInset + SidebarFooter.buttonSize.width + leadNameGap
    }
    private var leadInset: CGFloat {
        guard updateStatus != nil else { return Self.leadInsetBesideToggle }
        return Self.leadInsetBesideToggle + SidebarFooter.buttonSize.width + SidebarFooter.spacing
    }
    // Docking below this would leave the panes less than the window's own minimum, so the sidebar floats instead.
    static let minimumDockableWidth = HostWindow.minimumContentSize.width + SidebarView.width

    let column: SidebarColumn
    let lead = CollapsedSidebarLead()
    let edgeReveal: SidebarEdgeReveal
    private let collapsedToggle: IconButton
    private let updateButton = IconButton(
        symbol: "origami", size: SidebarFooter.buttonSize, accessibilityLabel: "", onClick: {})
    private var updateStatus: UpdateCardView.State?
    private let edge = NSLayoutGuide()
    private let canvasEdge = NSLayoutGuide()
    private(set) var isDocked: Bool
    private(set) var isRevealed = false
    private var revealHoldsFocus = false
    private var isPeekHeld = false
    private var edgeLeading: NSLayoutConstraint?
    private var canvasOffset: NSLayoutConstraint?
    private var leadLeading: NSLayoutConstraint?
    private var leadWidth: NSLayoutConstraint?
    private var tabBarLeading: NSLayoutConstraint?
    private var sidebarTop: NSLayoutConstraint?
    private var columnLeading: NSLayoutConstraint?
    private var columnBottom: NSLayoutConstraint?
    private var slideID = 0
    private var revealID = 0
    private var isSliding = false
    private var entries: [SidebarEntry] = []
    private var heads: [SidebarSectionItem] = []
    private var foldObserver: NSObjectProtocol?
    private var renderedRows: [SidebarRowItem] = []
    // What the sidebar shows below its tiles: one machine, which follows the active workspace, or all of them.
    private var selection = MachineTileRow.Choice.machine(nil)
    private var activeWorkspace: WorkspaceID?
    private var lastActive: [String?: WorkspaceID] = [:]
    private var agents: [SidebarAgentItem] = []
    private let onActivateRow: (SidebarRowID) -> Void
    private var branchProbes: [URL: GitRepoStatus.RefreshToken] = [:]
    var onLeave: () -> Void = {}
    var onFocusChanged: () -> Void = {}
    var onJump: (SurfaceID) -> Void = { _ in }
    var onCloseAgent: (SurfaceID) -> Void = { _ in }
    var onAddOnMachine: (String) -> Void = { _ in }
    var onRevealChanged: () -> Void = {}
    var onMoveWindowButtons: (_ to: HostWindow.WindowButtonPlacement, _ visible: Bool, _ animated: Bool) -> Void = {
        _, _, _ in
    }
    var onFocusYield: () -> Void = {}
    var onFocusRestore: () -> Void = {}
    var onOpenUpdate: () -> Void = {}
    var onMachineAction: (MachineAction) -> Void = { _ in }
    var onLeadListOpened: () -> Void = {}

    init(
        onPalette: @escaping () -> Void, onSettings: @escaping () -> Void, onToggle: @escaping () -> Void,
        onActivate: @escaping (SidebarRowID) -> Void, onNewWorktree: @escaping (SidebarRowID) -> Void,
        onRenameWorkspace: @escaping (WorkspaceID) -> Void, onCloseWorkspace: @escaping (WorkspaceID) -> Void,
        onAdd: @escaping () -> Void, docked: Bool? = nil, revealClock: MainClock
    ) {
        isDocked = docked ?? Self.lastChoiceIsDocked
        onActivateRow = onActivate
        edgeReveal = SidebarEdgeReveal(clock: revealClock)
        column = SidebarColumn(
            onPalette: onPalette, onSettings: onSettings, onToggle: onToggle, onActivate: onActivate,
            onNewWorktree: onNewWorktree, onRenameWorkspace: onRenameWorkspace, onCloseWorkspace: onCloseWorkspace,
            onAdd: onAdd)
        collapsedToggle = SidebarFooter.button("sidebar.left", "Toggle sidebar", .toggleSidebar, onToggle)
        lead.onActivate = onActivate
        updateButton.isHidden = true
        updateButton.onClick = { [weak self] in self?.onOpenUpdate() }
        edgeReveal.onReveal = { [weak self] in self?.reveal() }
        edgeReveal.onHide = { [weak self] in self?.hideReveal() }
        edgeReveal.isPinned = { [weak self] in self?.isRevealPinned() ?? false }
        edgeReveal.clickOutsideBelongsToTheCard = { [weak self] in
            guard let self else { return false }
            return view.isHoverCovered || isPinnedExternally()
        }
        edgeReveal.cardFrameInWindow = { [weak self] in
            guard let column = self?.column else { return nil }
            return column.convert(column.bounds, to: nil)
        }
        view.onHoverCoverChanged = { [weak self] _ in self?.edgeReveal.recheck() }
        view.onLeave = { [weak self] in
            self?.hideReveal(restoringFocus: false)
            self?.onLeave()
        }
        view.onFocusChanged = { [weak self] in self?.onFocusChanged() }
        view.onJump = { [weak self] in self?.onJump($0) }
        view.onCloseAgent = { [weak self] in self?.onCloseAgent($0) }
        view.onFold = { [weak self] key, folded in
            SidebarFolds.shared.setFolded(folded, key, state: self?.heads.first { $0.foldKey == key }?.state)
        }
        view.onMachineAction = { [weak self] in self?.onMachineAction($0) }
        view.onAddOnMachine = { [weak self] in self?.onAddOnMachine($0) }
        view.machineTiles.onSelect = { [weak self] in self?.select($0) }
        foldObserver = NotificationCenter.default.addObserver(
            forName: .sidebarFoldsDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.renderRows() }
        }
        lead.onListOpened = { [weak self] in self?.onLeadListOpened() }
        lead.onListClosed = { [weak self] in self?.onFocusRestore() }
    }

    isolated deinit {
        foldObserver.map(NotificationCenter.default.removeObserver)
    }

    var view: SidebarView { column.rows }

    var footer: SidebarFooter { column.footer }

    var edgeAnchor: NSLayoutXAxisAnchor { edge.leadingAnchor }
    var canvasLeadingAnchor: NSLayoutXAxisAnchor { canvasEdge.leadingAnchor }

    func install(in container: NSView, besideTabBar tabBar: TabBarView) {
        container.addSubview(collapsedToggle)
        container.addSubview(updateButton)
        container.addSubview(lead)
        container.addSubview(column)
        container.addLayoutGuide(edge)
        container.addLayoutGuide(canvasEdge)
        let edgeLeading = edge.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: edgeOffset)
        let canvasOffset = canvasEdge.leadingAnchor.constraint(equalTo: edge.leadingAnchor, constant: canvasGap)
        let leadLeading = lead.leadingAnchor.constraint(equalTo: edge.leadingAnchor, constant: leadLeadingOffset)
        let leadWidth = lead.widthAnchor.constraint(equalToConstant: leadOffset)
        let tabBarLeading = tabBar.leadingAnchor.constraint(equalTo: lead.trailingAnchor, constant: tabBarPull)
        let sidebarTop = column.topAnchor.constraint(equalTo: container.topAnchor, constant: ChromeMetrics.windowGutter)
        let columnLeading = column.leadingAnchor.constraint(equalTo: container.leadingAnchor)
        let columnBottom = column.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        self.columnLeading = columnLeading
        self.columnBottom = columnBottom
        self.edgeLeading = edgeLeading
        self.canvasOffset = canvasOffset
        self.leadLeading = leadLeading
        self.leadWidth = leadWidth
        self.tabBarLeading = tabBarLeading
        self.sidebarTop = sidebarTop
        NSLayoutConstraint.activate([
            edgeLeading,
            edge.widthAnchor.constraint(equalToConstant: 0),
            edge.topAnchor.constraint(equalTo: container.topAnchor),
            edge.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            canvasOffset,
            canvasEdge.widthAnchor.constraint(equalToConstant: 0),
            canvasEdge.topAnchor.constraint(equalTo: container.topAnchor),
            canvasEdge.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            columnLeading,
            sidebarTop,
            columnBottom,
            collapsedToggle.leadingAnchor.constraint(
                equalTo: container.leadingAnchor, constant: SidebarFooter.toggleInset),
            collapsedToggle.centerYAnchor.constraint(equalTo: tabBar.chipBandCenterYAnchor),
            updateButton.leadingAnchor.constraint(
                equalTo: collapsedToggle.trailingAnchor, constant: SidebarFooter.spacing),
            updateButton.centerYAnchor.constraint(equalTo: collapsedToggle.centerYAnchor),
            leadLeading,
            lead.centerYAnchor.constraint(equalTo: tabBar.chipBandCenterYAnchor),
            leadWidth,
            tabBarLeading,
        ])
        edgeReveal.install(in: container)
        settle()
        moveWindowButtons(animated: false)
    }

    private var edgeOffset: CGFloat { isDocked ? SidebarView.width : 0 }
    private var leadOffset: CGFloat { isDocked ? 0 : lead.contentWidth }
    // The lead is the name's box, so it starts its fill's bleed before the name, which sits beside the toggle.
    private var leadLeadingOffset: CGFloat { isDocked ? 0 : leadInset - PopoverPicker.plainBleed }
    // Docked, the first tab lines up with the pane edge; collapsed, it sits a small gap after the workspace name.
    private var tabBarPull: CGFloat {
        isDocked
            ? canvasGap + ChromeMetrics.windowGutter - TabBarView.leadingInset
            : CollapsedSidebarLead.tabGap - TabBarView.leadingInset
    }
    // The canvas insets itself by window-gutter; docked, it sits one pane-gap from the rows' fill, as from a drawer.
    private var canvasGap: CGFloat {
        isDocked ? ChromeMetrics.panelGap - ChromeMetrics.windowGutter - SidebarView.padding : 0
    }

    func toggle(holding surfaces: [TerminalSurface], in root: NSView) {
        guard let edgeLeading, let canvasOffset, let leadLeading, let leadWidth, let tabBarLeading, let columnLeading,
            let columnBottom, let contentTop = column.contentTop
        else { return }
        lead.closeList()
        let wasRevealed = isRevealed
        isRevealed = false
        revealID &+= 1
        edgeReveal.setRevealed(false)
        if wasRevealed { onRevealChanged() } else { handTheToggleToTheWindow() }
        isDocked.toggle()
        Self.lastChoiceIsDocked = isDocked
        if isDocked, !wasRevealed {
            parkWindowButtons(Self.windowButtonPlacement(onCard: false).shifted(by: -SidebarView.width))
        }
        moveWindowButtons(animated: true)
        column.setContentHidden(false)
        lead.isHidden = false
        Motion.fade(footer, to: isDocked ? 1 : 0, duration: Motion.pageSlideDuration)
        slideID &+= 1
        let animate =
            [
                (edgeLeading, edgeOffset), (canvasOffset, canvasGap), (leadLeading, leadLeadingOffset),
                (leadWidth, leadOffset),
                (tabBarLeading, tabBarPull), (columnLeading, 0), (columnBottom, 0), (contentTop, 0),
            ]
        guard !Motion.isReduceMotionEnabled() else {
            for (constraint, target) in animate { constraint.constant = target }
            stopFloating()
            settle()
            root.layoutSubtreeIfNeeded()
            return
        }
        let id = slideID
        isSliding = true
        if wasRevealed { column.fadeCard(duration: Motion.pageSlideDuration) }
        Motion.drawerSlide(
            panel: view, opening: isDocked,
            parkOffset: wasRevealed ? .zero : CGVector(dx: -SidebarView.width, dy: 0),
            animate: animate, in: root,
            beforeSlide: { for surface in surfaces { surface.setSizeSyncSuspended(true) } },
            completion: { [weak self] in
                for surface in surfaces { surface.setSizeSyncSuspended(false) }
                guard let self, self.slideID == id else { return }
                self.isSliding = false
                self.view.layer?.transform = CATransform3DIdentity
                self.stopFloating()
                self.applyLeadWidth()
                self.settle()
                self.edgeReveal.rearmIfPointerRests()
            })
    }

    private func stopFloating() {
        column.setFloating(false)
        column.layer?.opacity = 1
        column.layer?.transform = CATransform3DIdentity
    }

    // Not the user's choice to collapse, so the remembered one is left alone for the next window.
    func yieldToNarrowWindow(in root: NSView) {
        guard isDocked, let edgeLeading, let canvasOffset, let leadLeading, let leadWidth, let tabBarLeading
        else { return }
        if view.hasFocus { onFocusRestore() }
        isRevealed = false
        revealHoldsFocus = false
        revealID &+= 1
        edgeReveal.setRevealed(false)
        isDocked = false
        moveWindowButtons(animated: false)
        slideID &+= 1
        isSliding = false
        columnLeading?.constant = 0
        columnBottom?.constant = 0
        stopFloating()
        edgeLeading.constant = edgeOffset
        canvasOffset.constant = canvasGap
        leadLeading.constant = leadLeadingOffset
        leadWidth.constant = leadOffset
        tabBarLeading.constant = tabBarPull
        view.layer?.transform = CATransform3DIdentity
        settle()
        applyLeadWidth()
        root.layoutSubtreeIfNeeded()
    }

    private func settle() {
        column.setContentHidden(!isShown)
        column.setToggleHidden(!isShown)
        footer.layer?.opacity = isShown ? 1 : 0
        lead.isHidden = isDocked
        setCollapsedControlsHidden(isDocked)
    }

    private func setCollapsedControlsHidden(_ hidden: Bool) {
        collapsedToggle.isHidden = hidden
        updateButton.isHidden = hidden || updateStatus == nil
    }

    func setUpdateStatus(_ status: UpdateCardView.State?) {
        let hadButton = updateStatus != nil
        updateStatus = status
        if let status {
            updateButton.setLabel(status.title)
            let isCritical = status.role == \.warning
            updateButton.activity = isCritical ? .warning : .live
            updateButton.setAccessibilityValue(isCritical ? "Security update" : nil)
        }
        updateButton.isHidden = collapsedToggle.isHidden || status == nil
        guard hadButton != (status != nil) else { return }
        applyLeadWidth()
    }

    // Only ever swapped while the card covers the window's toggle, so neither one is seen arriving or leaving.
    private func handTheToggleToTheWindow() {
        column.setToggleHidden(true)
        setCollapsedControlsHidden(false)
    }

    var isShown: Bool { isDocked || isRevealed }

    // The titlebar's buttons travel and fade with the column, from or to its parked spot past the window's edge.
    private func moveWindowButtons(animated: Bool) {
        if isShown {
            onMoveWindowButtons(Self.windowButtonPlacement(onCard: isRevealed), true, animated)
        } else {
            let wasOnCard = column.isFloating
            let park = wasOnCard ? revealPark.dx : -SidebarView.width
            onMoveWindowButtons(Self.windowButtonPlacement(onCard: wasOnCard).shifted(by: park), false, animated)
        }
    }

    private func parkWindowButtons(_ placement: HostWindow.WindowButtonPlacement) {
        onMoveWindowButtons(placement, false, false)
    }

    // Centered in the strip above the rows, the close button's edge on the heading's, docked or on the card.
    private static func windowButtonPlacement(onCard: Bool) -> HostWindow.WindowButtonPlacement {
        let cardInset = onCard ? ChromeMetrics.windowGutter : 0
        return HostWindow.WindowButtonPlacement(
            leading: cardInset + SidebarView.captionLeading,
            centerFromTop: ChromeMetrics.windowGutter + cardInset + SidebarView.windowButtonCenterY)
    }

    private func applyRevealInsets() {
        columnLeading?.constant = ChromeMetrics.windowGutter
        columnBottom?.constant = -ChromeMetrics.windowGutter
    }

    private var revealPark: CGVector {
        CGVector(dx: -(SidebarView.width + ChromeMetrics.windowGutter), dy: 0)
    }

    func reveal(takingFocus: Bool = false) {
        guard !isDocked, !isRevealed, !isSliding, columnLeading != nil, columnBottom != nil else { return }
        lead.closeList()
        isRevealed = true
        revealHoldsFocus = takingFocus
        isPeekHeld = false
        revealID &+= 1
        let id = revealID
        applyRevealInsets()
        column.setFloating(true)
        edgeReveal.setRevealed(true)
        settle()
        column.superview?.layoutSubtreeIfNeeded()
        parkWindowButtons(Self.windowButtonPlacement(onCard: true).shifted(by: revealPark.dx))
        moveWindowButtons(animated: true)
        Motion.slideFade(column, appearing: true, from: revealPark) { [weak self] in
            guard let self, self.revealID == id else { return }
            self.setCollapsedControlsHidden(true)
        }
        onRevealChanged()
        guard takingFocus else { return }
        onFocusYield()
        focusActiveRow()
    }

    // Taking the keyboard also takes the card off the pointer, which no longer dismisses it.
    func focusRevealedCard() {
        guard isRevealed, !revealHoldsFocus else { return }
        revealHoldsFocus = true
        onFocusYield()
        focusActiveRow()
    }

    func toggleFloat() {
        if isRevealed { hideReveal() } else { reveal(takingFocus: true) }
    }

    // The keyboard opened it, so the pointer wandering off is no reason to put it away.
    func togglePeek() {
        guard !isRevealed else { return hideReveal() }
        reveal()
        isPeekHeld = isRevealed
    }

    func hideReveal(restoringFocus: Bool = true) {
        guard isRevealed, let columnLeading, let columnBottom else { return }
        let handBackFocus = restoringFocus && view.hasFocus
        isRevealed = false
        revealHoldsFocus = false
        revealID &+= 1
        let id = revealID
        edgeReveal.setRevealed(false)
        setCollapsedControlsHidden(false)
        moveWindowButtons(animated: true)
        onRevealChanged()
        if handBackFocus { onFocusRestore() }
        Motion.slideFade(column, appearing: false, from: revealPark) { [weak self] in
            guard let self, self.revealID == id else { return }
            columnLeading.constant = 0
            columnBottom.constant = 0
            self.column.setFloating(false)
            self.column.layer?.opacity = 1
            self.column.layer?.transform = CATransform3DIdentity
            self.settle()
        }
    }

    var isHoverCovered: Bool { view.isHoverCovered }

    private func isRevealPinned() -> Bool {
        view.hasFocus || view.isHoverCovered || isPeekHeld || isPinnedExternally()
    }

    var isPinnedExternally: () -> Bool = { false }

    func render(
        order: WorkspaceOrder, workspaces: [WorkspaceController], active: WorkspaceController?,
        machines: [TerminalKit.Machine] = [], newerLayout: Set<String> = []
    ) {
        heads = Self.heads(of: order, machines: machines, newerLayout: newerLayout)
        #if DEBUG
            heads = SidebarFakeMachines.adding(to: heads)
        #endif
        let byID = Dictionary(uniqueKeysWithValues: workspaces.map { ($0.id, $0) })
        let numbers = Dictionary(uniqueKeysWithValues: order.navigableWorkspaces.enumerated().map { ($1, $0 + 1) })
        let offline = Set(machines.filter(\.state.isOffline).map(\.id))
        let next = order.sections.flatMap { section in
            section.entries.compactMap { entry in
                var row = self.entry(entry, on: section.machine, byID, numbers, active)
                row?.isOffline = section.machine.map(offline.contains) == true
                return row
            }
        }
        let foldersChanged = next.compactMap(\.folder) != entries.compactMap(\.folder)
        entries = next
        if let active, active.id != activeWorkspace, selection != .all {
            selection = .machine(active.machineID)
        }
        activeWorkspace = active?.id
        if let active { lastActive[active.machineID] = active.id }
        if case .machine(let machine) = selection, !heads.contains(where: { $0.machine == machine }) {
            selection = .machine(active?.machineID)
        }
        renderRows()
        if foldersChanged { refreshBranches() }
    }

    private func entry(
        _ entry: WorkspaceOrder.Entry, on machine: String?, _ byID: [WorkspaceID: WorkspaceController],
        _ numbers: [WorkspaceID: Int], _ active: WorkspaceController?
    ) -> SidebarEntry? {
        switch entry {
        case .workspace(let id), .worktree(let id):
            guard let workspace = byID[id] else { return nil }
            let kind = workspace.origin.map(SidebarEntry.Kind.worktree) ?? .workspace
            return SidebarEntry(
                row: .workspace(id), kind: kind, name: workspace.name, pinnedName: workspace.pinnedName,
                folder: workspace.folder,
                number: numbers[id], isActive: workspace === active,
                isConfigured: workspace.isConfigured, isWorktreeRemoved: workspace.isWorktreeRemoved,
                machine: machine)
        case .ghost(let parent):
            return SidebarEntry(
                row: .ghost(parent.path.standardizedFileURL.path, machine: machine), kind: .ghost,
                name: parent.title, pinnedName: nil, folder: nil, number: nil, isActive: false, isConfigured: true,
                isWorktreeRemoved: false, machine: machine)
        }
    }

    var hasFocus: Bool { view.hasFocus }

    func setHoverCovered(_ covered: Bool) { view.setHoverCovered(covered) }

    var focusedRow: SidebarRowID? { view.focusedRow }

    var focusedStop: SidebarFocusStop? { view.focusedStop }

    @discardableResult
    func focusRow(_ id: SidebarRowID) -> Bool { isShown && view.focusRow(id) }

    @discardableResult
    func focusStop(_ stop: SidebarFocusStop) -> Bool { isShown && view.focusStop(stop) }

    enum NewWorktreeRefusal: CaseIterable {
        case worktree, unconfigured, notARepo, anotherMachine, agent

        init?(_ entry: SidebarEntry) {
            guard !entry.rowItem().makesWorktrees else { return nil }
            guard entry.machine == nil else {
                self = .anotherMachine
                return
            }
            switch entry.kind {
            case .worktree: self = .worktree
            case .workspace where !entry.isConfigured: self = .unconfigured
            case .workspace, .ghost: self = .notARepo
            }
        }

        var message: String {
            let chord = CommandCatalog.spec(for: .createWorktree).shortcut
            let picker = CommandCatalog.spec(for: .toggleRepoPicker).shortcut
            switch self {
            case .worktree: return "A worktree starts from its workspace.\nPress \(chord) on the workspace above it."
            case .unconfigured: return "This workspace isn't configured.\nSet one up with Add Workspace… in \(picker)."
            case .notARepo: return "This workspace isn't a git repository.\nWorktrees need a git repository."
            case .anotherMachine:
                return "This workspace is on another machine.\nWorktrees start from workspaces on this Mac."
            case .agent: return "Agents don't start worktrees.\nPress \(chord) on a workspace row."
            }
        }
    }

    var focusedWorktreeParent: SidebarRowID? {
        guard let row = view.focusedRow, let entry = entries.first(where: { $0.row == row }),
            entry.rowItem().makesWorktrees
        else { return nil }
        return row
    }

    var focusedWorktreeRefusal: NewWorktreeRefusal? {
        if view.agentsSectionHasFocus { return .agent }
        guard let row = view.focusedRow, let entry = entries.first(where: { $0.row == row }) else { return nil }
        return NewWorktreeRefusal(entry)
    }

    func focusActiveRow() {
        let visible = entries.filter { view.isShown($0.row) }
        guard let row = (visible.first(where: \.isActive) ?? visible.first)?.row else { return }
        view.focusRow(row)
    }

    func refreshBranches() {
        let folders = Set(entries.filter { $0.machine == nil }.compactMap(\.folder?.standardizedFileURL))
            .subtracting(branchProbes.keys)
        for folder in folders {
            branchProbes[folder] = GitRepoStatus.refresh([folder], on: .thisMac) { [weak self] in
                self?.landBranchProbe(folder)
            }
        }
    }

    // The cache is shared with other windows, the picker and Settings, so change is judged against these rows.
    private func landBranchProbe(_ folder: URL) {
        branchProbes[folder] = nil
        let rows = entries.map { $0.rowItem() }
        if rows != renderedRows { renderRows() }
    }

    // Sections show once a second machine exists. With one, the sidebar is the Workspaces section alone.
    private static func heads(
        of order: WorkspaceOrder, machines: [TerminalKit.Machine], newerLayout: Set<String>
    ) -> [SidebarSectionItem] {
        guard order.sections.count > 1 else { return [.thisMacAlone(rows: [])] }
        let byID = Dictionary(machines.map { ($0.id, $0) }) { first, _ in first }
        return order.sections.map { section in
            let listed = section.machine.flatMap { byID[$0] }
            let foldKey = section.machine.map { _ in listed?.id } ?? SidebarFolds.thisMac
            let name = section.machineName ?? SidebarSectionItem.thisMacName
            return SidebarSectionItem(
                machine: section.machine, title: name, foldKey: foldKey,
                isFolded: false, state: listed?.state,
                addsWorkspace: section.machine.map { _ in
                    listed.map { MachineWorkspaces.opensWorkspaces($0, newerLayout: newerLayout) } == true
                } ?? true,
                notice: section.machine.flatMap {
                    newerLayout.contains($0) ? SidebarSectionItem.newerLayoutNotice(name) : nil
                }, action: listed.flatMap(MachineAction.offered), rows: [])
        }
    }

    // One machine takes the plain Workspaces caption, since its tile names it. All of them each take their name.
    // No section folds.
    private func renderRows() {
        renderedRows = entries.map { $0.rowItem() }
        let rowsByMachine = Dictionary(grouping: zip(entries, renderedRows)) { $0.0.machine }
        let showsAll = heads.count > 1 && selection == .all
        let shown = heads.count > 1 && !showsAll ? heads.filter { .machine($0.machine) == selection } : heads
        view.render(
            shown.map { head in
                SidebarSectionItem(
                    machine: head.machine, title: showsAll ? head.title : SidebarSectionItem.workspacesTitle,
                    foldKey: nil, isFolded: false,
                    state: head.state, addsWorkspace: head.addsWorkspace, notice: head.notice, action: head.action,
                    rows: rowsByMachine[head.machine]?.map(\.1) ?? fakeRows(on: head.machine))
            })
        renderMachineTiles()
        lead.setItems(renderedRows.filter { !$0.isLabel })
        renderLead()
    }

    private func renderLead() {
        guard let active = entries.first(where: \.isActive) else { return }
        if case .worktree(let origin) = active.kind {
            let branch = active.pinnedName ?? active.folder.flatMap { GitRepoStatus.branch($0, on: .thisMac) }
            lead.setWorkspaceName(origin.parent.title, worktree: branch ?? origin.name)
        } else {
            lead.setWorkspaceName(active.name)
        }
        applyLeadWidth()
    }

    // The slide animates these constants, so writing them mid-flight would snap the lead and the tab bar to the end.
    private func applyLeadWidth() {
        guard !isSliding, !isDocked else { return }
        leadLeading?.constant = leadLeadingOffset
        leadWidth?.constant = lead.contentWidth
    }

    func renderAgents(_ items: [SidebarAgentItem]) {
        agents = items
        #if DEBUG
            agents += SidebarFakeMachines.agents
        #endif
        renderAgentList()
        renderMachineTiles()
    }

    private func renderAgentList() {
        switch selection {
        case .all where heads.count > 1:
            view.renderAgents(
                MachineAgents.groupsOnEveryMachine(agents, machines: heads.map { ($0.machine, $0.title) }))
        case .all: view.renderAgents(MachineAgents.groups(agents, on: nil))
        case .machine(let machine): view.renderAgents(MachineAgents.groups(agents, on: machine))
        }
    }

    private var choices: [MachineTileRow.Choice] { [.all] + heads.map { .machine($0.machine) } }

    private func renderMachineTiles() {
        let badges = MachineAgents.badges(agents)
        let all = MachineTileRow.Tile(
            choice: .all, name: MachineTileRow.allTitle, signature: "", badge: nil, isOffline: false)
        let machines = heads.map { head in
            MachineTileRow.Tile(
                choice: .machine(head.machine), name: head.title, signature: head.machine ?? head.title,
                badge: badges[head.machine], isOffline: head.isOffline)
        }
        view.machineTiles.render(heads.count > 1 ? [all] + machines : machines, current: selection)
    }

    private func fakeRows(on machine: String?) -> [SidebarRowItem] {
        #if DEBUG
            SidebarFakeMachines.rows(on: machine) ?? []
        #else
            []
        #endif
    }

    // Wraps at both ends, like the workspace keys.
    func stepMachine(_ delta: Int) {
        let choices = choices
        guard heads.count > 1, let index = choices.firstIndex(of: selection) else { return }
        select(choices[(index + delta + choices.count) % choices.count])
    }

    // A machine goes to its last active workspace, else its first, and one with none shows its empty list.
    // All keeps the active workspace.
    private func select(_ choice: MachineTileRow.Choice) {
        guard choice != selection else { return }
        guard case .machine(let machine) = choice else {
            selection = .all
            renderRows()
            renderAgentList()
            return
        }
        let onMachine = entries.filter { entry in
            guard entry.machine == machine, case .workspace = entry.row else { return false }
            return true
        }
        let remembered = lastActive[machine].flatMap { id in onMachine.first { $0.row == .workspace(id) } }
        selection = choice
        if let target = remembered ?? onMachine.first { onActivateRow(target.row) }
        renderRows()
        renderAgentList()
    }

    func markShownAgent(_ shown: SurfaceID?) { view.markShownAgent(shown) }

    func setOpenModal(palette: Bool, settings: Bool) {
        footer.setPaletteOpen(palette)
        view.setSettingsOpen(settings)
    }

    func setKeepAwakeActivity(_ activity: IconButton.Activity?) {
        collapsedToggle.activity = activity
        collapsedToggle.setAccessibilityValue(
            activity.map { $0 == .warning ? "Keep Awake on, battery low" : "Keep Awake on" })
    }

    func setHiddenButtons(_ hidden: Set<ToolbarButton>) {
        footer.setHiddenButtons(hidden)
        view.setSettingsButtonHidden(hidden.contains(.settings))
    }

    func shutdown() {
        edgeReveal.shutdown()
        for token in branchProbes.values { token.cancel() }
    }

    func reapplyChromeLayout() {
        sidebarTop?.constant = ChromeMetrics.windowGutter
        applyLeadWidth()
        if !isSliding { tabBarLeading?.constant = tabBarPull }
        canvasOffset?.constant = canvasGap
        if isRevealed { applyRevealInsets() }
        edgeReveal.reapplyLiveRegion()
        column.reapplyCorners()
        view.reapplyWindowButtonStrip()
        moveWindowButtons(animated: false)
    }

    var windowToggleForTesting: IconButton { collapsedToggle }

    var updateButtonForTesting: IconButton { updateButton }

    var liveToggleForTesting: IconButton { column.toggle.isHidden ? collapsedToggle : column.toggle }

    static func resetLastChoiceForTesting() { lastChoiceIsDocked = true }

    var branchProbesInFlightForTesting: Set<URL> { Set(branchProbes.keys) }

    #if DEBUG
        var branchProbesSettledForTesting: Bool { branchProbes.values.allSatisfy(\.isSettledForTesting) }
    #endif

    func holdBranchProbeForTesting(_ folder: URL) {
        branchProbes[folder.standardizedFileURL] = GitRepoStatus.RefreshToken()
    }
}
