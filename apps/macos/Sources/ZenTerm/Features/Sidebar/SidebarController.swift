import AppKit
import AppLog
import TerminalKit
import WorktreeKit
import ZenTermCore

// Docks and collapses one window's sidebar, and owns the edges the canvas, tool floats and tab bar start from.
@MainActor
final class SidebarController {
    // The workspace name gives way first in a narrow window, then the tabs. Over `windowSizeStayPut`, neither would.
    static let leadWidthPriority = NSLayoutConstraint.Priority.windowSizeStayPut - 2
    private static let leadNameGap: CGFloat = ChromeMetrics.Spacing.s6
    private var hasTabBarAtTop: Bool { GeneralConfig.current.tabBarPosition == .top }
    // The window buttons lead a tab bar at the top, and the toggle follows them.
    private var collapsedToggleInset: CGFloat {
        guard hasTabBarAtTop else { return SidebarFooter.toggleInset }
        return SidebarView.captionLeading + windowButtonsWidth() + ChromeMetrics.Spacing.s8
    }
    private var leadInset: CGFloat {
        let besideToggle = collapsedToggleInset + SidebarFooter.buttonSize.width + Self.leadNameGap
        guard updateEntry != nil else { return besideToggle }
        return besideToggle + SidebarFooter.buttonSize.width + SidebarFooter.spacing
    }
    // Docking below this would leave the panes less than the window's own minimum, so the sidebar floats instead.
    static let minimumDockableWidth = HostWindow.minimumContentSize.width + SidebarView.width
    private static var dockedCanvasGap: CGFloat {
        ChromeMetrics.panelGap - ChromeMetrics.windowGutter - SidebarView.padding
    }
    // The width a docked sidebar takes from the canvas.
    static var dockedWidth: CGFloat { SidebarView.width + dockedCanvasGap }

    // Docked, the sidebar needs the window's own minimum beside it and room for the panes at their floors.
    // `panesNeed` is the frame width the active tab's panes need with the sidebar as it sits now, docked or not.
    static func canDock(contentWidth: CGFloat, frameWidth: CGFloat, panesNeed: CGFloat?, docked: Bool) -> Bool {
        let panes = panesNeed.map { $0 + (docked ? 0 : dockedWidth) } ?? 0
        return contentWidth >= minimumDockableWidth && frameWidth >= panes
    }

    func canDock(in window: HostWindow, atFrameWidth width: CGFloat, countingPanes: Bool = true) -> Bool {
        let content = window.contentRect(forFrameRect: NSRect(x: 0, y: 0, width: width, height: window.frame.height))
        let panes = countingPanes ? window.paneFloorSize(window.frame.size)?.width : nil
        return Self.canDock(contentWidth: content.width, frameWidth: width, panesNeed: panes, docked: isDocked)
    }

    let column: SidebarColumn
    let lead = CollapsedSidebarLead()
    let edgeReveal: SidebarEdgeReveal
    private let collapsedToggle: IconButton
    private let updateButton = IconButton(
        symbol: "origami", size: SidebarFooter.buttonSize, accessibilityLabel: "", onClick: {})
    private var updateEntry: UpdateEntryPoint?
    private let edge = NSLayoutGuide()
    private let canvasEdge = NSLayoutGuide()
    private(set) var isDocked: Bool
    private(set) var isRevealed = false
    private var revealHoldsFocus = false
    private var isPeekHeld = false
    private var edgeLeading: NSLayoutConstraint?
    private var canvasOffset: NSLayoutConstraint?
    private var leadLeading: NSLayoutConstraint?
    private var collapsedToggleLeading: NSLayoutConstraint?
    private var leadWidth: NSLayoutConstraint?
    private var tabBarLeading: NSLayoutConstraint?
    private var columnLeading: NSLayoutConstraint?
    private var columnBottom: NSLayoutConstraint?
    private var slideID = 0
    private var revealID = 0
    private var isSliding = false
    private var order = WorkspaceOrder([])
    private var entries: [SidebarEntry] = []
    private var heads: [SidebarSectionItem] = []
    private var scope = SidebarMachineScope.all
    private var activeMachine: String??
    // The tile last picked. It outlives its machine going offline, while `scope` shows All Machines.
    private(set) var chosenScope = SidebarMachineScope.all
    private var appearanceObserver: NSObjectProtocol?
    private var foldObserver: NSObjectProtocol?
    private var renderedRows: [SidebarRowItem] = []
    private var agents: [SidebarAgentItem] = []
    private var waitingStates: [WorkspaceID: AttentionTone] = [:]
    // States the Agents filter hides, with their rows.
    private var hiddenStates: Set<AttentionTone> = []
    private var groupsAgentsByMachine = true
    private var branchProbes: [URL: GitRepoStatus.RefreshToken] = [:]
    private var floatFocusReturn: (surface: SurfaceID, stop: SidebarFocusStop)?
    var isFloatSurface: (SurfaceID) -> Bool = { _ in false }
    var canRestoreFloatFocus: () -> Bool = { true }
    private let probeBranch: (URL, @escaping () -> Void) -> GitRepoStatus.RefreshToken
    let folds: SidebarFolds
    private let agentFolds: SidebarFolds
    var onFoldsChanged: () -> Void = {}
    var onScopeChosen: () -> Void = {}
    var onMachinePicked: (SidebarMachineScope) -> Void = { _ in }
    var onLeave: () -> Void = {}
    var onFocusChanged: () -> Void = {}
    var onJump: (SurfaceID) -> Void = { _ in }
    var onCloseAgent: (SurfaceID) -> Void = { _ in }
    // Nil is this Mac.
    var onAddOnMachine: (String?) -> Void = { _ in }
    var onEditMachine: (String?) -> Void = { _ in }
    var onRevealChanged: () -> Void = {}
    var onMoveWindowButtons: (_ to: HostWindow.WindowButtonPlacement, _ visible: Bool, _ animated: Bool) -> Void = {
        _, _, _ in
    }
    var windowButtonsWidth: () -> CGFloat = { 0 }
    var onFocusYield: () -> Void = {}
    var onFocusRestore: () -> Void = {}
    var onOpenUpdate: () -> Void = {}
    var onMachineAction: (MachineAction) -> Void = { _ in }
    var onLeadListOpened: () -> Void = {}

    init(
        onPalette: @escaping () -> Void, onSettings: @escaping () -> Void, onToggle: @escaping () -> Void,
        onActivate: @escaping (SidebarRowID) -> Void,
        onRowAction: @escaping (SidebarRowAction, SidebarRowID) -> Void, onAdd: @escaping () -> Void,
        docked: Bool? = nil, revealClock: MainClock,
        folds: SidebarFolds = .shared, agentFolds: SidebarFolds = .agents,
        probeBranch: @escaping (URL, @escaping () -> Void) -> GitRepoStatus.RefreshToken = {
            GitRepoStatus.refresh([$0], on: .thisMac, completion: $1)
        }
    ) {
        self.probeBranch = probeBranch
        self.folds = folds
        self.agentFolds = agentFolds
        isDocked = docked ?? SidebarDockMemory.shared.isDocked
        edgeReveal = SidebarEdgeReveal(clock: revealClock)
        column = SidebarColumn(
            onPalette: onPalette, onSettings: onSettings, onToggle: onToggle, onActivate: onActivate,
            onRowAction: onRowAction, onAdd: onAdd)
        collapsedToggle = SidebarFooter.button("sidebar.left", "Toggle sidebar", .command(.toggleSidebar), onToggle)
        lead.onActivate = onActivate
        lead.onRowAction = onRowAction
        updateButton.isHidden = true
        updateButton.onClick = { [weak self] in self?.onOpenUpdate() }
        column.onOpenUpdate = { [weak self] in self?.onOpenUpdate() }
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
        view.onJump = { [weak self] surface in
            self?.rememberFloatFocus(for: surface, isFloat: self?.isFloatSurface(surface) == true)
            self?.onJump(surface)
        }
        view.onCloseAgent = { [weak self] in self?.onCloseAgent($0) }
        view.onFold = { [weak self] key, folded in
            folds.setFolded(folded, key, state: self?.heads.first { $0.foldKey == key }?.state)
        }
        view.onAgentFold = { key, folded in agentFolds.setFolded(folded, key) }
        view.onMachineAction = { [weak self] in self?.onMachineAction($0) }
        view.onAddOnMachine = { [weak self] in self?.onAddOnMachine($0) }
        view.machineMenu = { [weak self] in self?.machineMenu(for: $0) }
        view.machineViews.onAction = { [weak self] in self?.onMachineAction($0) }
        view.machineViews.onSelect = { [weak self] next in
            guard let self else { return }
            choose(next)
            switchScope(to: next)
            onMachinePicked(next)
        }
        view.agentFilter.onPress = { [weak self] in
            guard let self else { return }
            view.agentFilter.toggle(agentFilterSections()) { [weak self] in self?.toggleAgentFilter(at: $0) }
        }
        appearanceObserver = NotificationCenter.default.addObserver(
            forName: MachineAppearance.didChange, object: UserDefaults.standard, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.renderRows()
                self.renderAgents(self.agents)
            }
        }
        foldObserver = NotificationCenter.default.addObserver(
            forName: .sidebarFoldsDidChange, object: nil, queue: .main
        ) { [weak self] note in
            let changed = note.object as? SidebarFolds
            MainActor.assumeIsolated {
                guard let self, changed === self.folds || changed === self.agentFolds else { return }
                self.renderRows()
                self.renderAgents(self.agents)
                if changed === self.folds { self.onFoldsChanged() }
            }
        }
        lead.onListOpened = { [weak self] in self?.onLeadListOpened() }
        lead.onListClosed = { [weak self] in self?.onFocusRestore() }
    }

    isolated deinit {
        appearanceObserver.map(NotificationCenter.default.removeObserver)
        foldObserver.map(NotificationCenter.default.removeObserver)
    }

    var view: SidebarView { column.rows }
    var floatFlightFloor: NSView { column }

    private func rememberFloatFocus(for surface: SurfaceID, isFloat: Bool) {
        guard isFloat, view.hasFocus else { return }
        guard let stop = view.focusedStop else { return }
        floatFocusReturn = (surface, stop)
    }

    func restoreFloatFocus(
        _ surface: SurfaceID?, or fallback: (@MainActor () -> Void)? = nil
    ) {
        guard canRestoreFloatFocus() else {
            floatFocusReturn = nil
            fallback?()
            return
        }
        guard let pending = floatFocusReturn else {
            fallback?()
            return
        }
        guard pending.surface == surface else { return }
        floatFocusReturn = nil
        guard focusStop(pending.stop) else {
            fallback?()
            return
        }
        onFocusChanged()
    }

    func floatHome(for surface: SurfaceID) -> NSView? {
        guard !isSliding, isDocked || isRevealed else { return nil }
        if let layer = column.layer, Motion.isRunning(on: layer, keyPath: "opacity") { return nil }
        return view.floatHome(for: surface)
    }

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
        leadWidth.priority = Self.leadWidthPriority
        let tabBarLeading = tabBar.leadingAnchor.constraint(equalTo: lead.trailingAnchor, constant: tabBarPull)
        let sidebarTop = column.topAnchor.constraint(equalTo: container.topAnchor, constant: ChromeMetrics.windowGutter)
        let columnLeading = column.leadingAnchor.constraint(equalTo: container.leadingAnchor)
        let columnBottom = column.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        let collapsedToggleLeading = collapsedToggle.leadingAnchor.constraint(
            equalTo: container.leadingAnchor, constant: collapsedToggleInset)
        self.collapsedToggleLeading = collapsedToggleLeading
        self.columnLeading = columnLeading
        self.columnBottom = columnBottom
        self.edgeLeading = edgeLeading
        self.canvasOffset = canvasOffset
        self.leadLeading = leadLeading
        self.leadWidth = leadWidth
        self.tabBarLeading = tabBarLeading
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
            collapsedToggleLeading,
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
    // The lead is the name's box, so its fill, not the name, sits beside the toggle.
    private var leadLeadingOffset: CGFloat { isDocked ? 0 : leadInset - ChromeMetrics.Spacing.s4 }
    // Docked, the first tab lines up with the pane edge; collapsed, it sits a small gap after the workspace name.
    private var tabBarPull: CGFloat {
        isDocked
            ? canvasGap + ChromeMetrics.windowGutter - TabBarView.leadingInset
            : CollapsedSidebarLead.tabGap - TabBarView.leadingInset
    }
    // The canvas insets itself by the window gutter; docked, it sits one pane-gap from the rows' fill, as from a drawer.
    private var canvasGap: CGFloat { isDocked ? Self.dockedCanvasGap : 0 }

    func toggle(holding surfaces: [TerminalSurface], in root: NSView) {
        guard let edgeLeading, let canvasOffset, let leadLeading, let leadWidth, let tabBarLeading, let columnLeading,
            let columnBottom, let contentTop = column.contentTop
        else { return }
        lead.closeList()
        let wasRevealed = isRevealed
        isRevealed = false
        revealID &+= 1
        edgeReveal.setRevealed(false)
        if wasRevealed { onRevealChanged() }
        isDocked.toggle()
        if !wasRevealed { swapToggles() }
        SidebarDockMemory.shared.remember(isDocked)
        if isDocked, !wasRevealed, !hasTabBarAtTop {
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

    // Not the user's choice to collapse, so the remembered one is left alone for the next window. The panes count
    // only when `forPanes`, so a sidebar docked beside squeezed panes stays put through a resize that does not narrow.
    func yield(to window: HostWindow, atFrameWidth width: CGFloat? = nil, forPanes: Bool, in root: NSView) {
        let width = width ?? window.frame.width
        guard isDocked, !canDock(in: window, atFrameWidth: width, countingPanes: forPanes), let edgeLeading,
            let canvasOffset, let leadLeading, let leadWidth, let tabBarLeading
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
        for button in [collapsedToggle, updateButton] { button.layer?.opacity = 1 }
        column.settleWindowButtonStrip()
        footer.layer?.opacity = isShown ? 1 : 0
        lead.isHidden = isDocked
        setCollapsedControlsHidden(isDocked)
    }

    private func setCollapsedControlsHidden(_ hidden: Bool) {
        collapsedToggle.isHidden = hidden
        updateButton.isHidden = hidden || updateEntry == nil
    }

    func setUpdateEntry(_ entry: UpdateEntryPoint?) {
        column.showUpdateEntry(entry)
        guard entry != updateEntry else { return }
        let hadButton = updateEntry != nil
        updateEntry = entry
        if let entry {
            updateButton.setLabel(entry.title)
            updateButton.setAccessibilityLabel(entry.accessibilityLabel)
            updateButton.activity = entry.isCritical ? .warning : .live
        }
        updateButton.isHidden = collapsedToggle.isHidden || entry == nil
        guard hadButton != (entry != nil) else { return }
        applyLeadWidth()
    }

    // With the bar at the bottom both toggles share one spot, so the window's stands in for the slide unseen.
    // With it at the top the sidebar's rides out with the rows, and the window's fades in beside the window buttons.
    private func swapToggles() {
        column.setToggleHidden(!hasTabBarAtTop)
        setCollapsedControlsHidden(false)
        guard hasTabBarAtTop else { return }
        column.fadeWindowButtonStrip(appearing: isDocked)
        for control in [collapsedToggle, updateButton] {
            control.layer?.opacity = isDocked ? 1 : 0
            Motion.fade(control, to: isDocked ? 0 : 1, duration: Motion.pageSlideDuration)
        }
    }

    var isShown: Bool { isDocked || isRevealed }

    // The titlebar's buttons travel and fade with the column, from or to its parked spot past the window's edge.
    // Beside a tab bar at the top they stay, and only shift onto the card and back.
    private func moveWindowButtons(animated: Bool) {
        if isShown || hasTabBarAtTop {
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
        if hasTabBarAtTop {
            column.fadeWindowButtonStrip(appearing: true)
        } else {
            parkWindowButtons(Self.windowButtonPlacement(onCard: true).shifted(by: revealPark.dx))
        }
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
        if hasTabBarAtTop { column.fadeWindowButtonStrip(appearing: false) }
        isRevealed = false
        view.cancelRename()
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

    // With one machine the heading is Workspaces, which names no machine.
    func machineMenu(for machine: String?) -> MachineMenu? {
        guard heads.count > 1, let head = heads.first(where: { $0.machine == machine }) else { return nil }
        return MachineMenu(head, listsThisMac: GeneralConfig.current.machineTiles) { [weak self] action in
            switch action {
            case .start(let start): self?.onMachineAction(start)
            case .newWorkspace: self?.onAddOnMachine(machine)
            case .edit: self?.onEditMachine(machine)
            }
        }
    }

    private func choose(_ next: SidebarMachineScope) {
        guard next != chosenScope else { return }
        chosenScope = next
        onScopeChosen()
    }

    private func switchScope(to next: SidebarMachineScope) {
        guard scope != next else { return }
        showScope(next) {
            renderRows()
            renderAgents(agents)
        }
    }

    var shownScope: SidebarMachineScope { scope }

    // Not `shownScope`, which a rename on another machine turns to All while its field is open.
    func offersTile(of machine: String?) -> Bool {
        guard GeneralConfig.current.machineTiles, heads.count > 1 else { return false }
        return heads.first { $0.machine == machine }?.isOffline == false
    }

    // All stays put. A picked machine that is offline is forgotten once the window moves to another one.
    func follow(_ machine: String?) {
        guard chosenScope != .all, chosenScope != .machine(machine) else { return }
        let next: SidebarMachineScope = scope == .all ? .all : .machine(machine)
        choose(next)
        switchScope(to: next)
    }

    func machineTitle(_ id: String?) -> String {
        heads.first { $0.machine == id }?.displayTitle ?? SidebarSectionItem.thisMacName
    }

    func restoreScope(_ saved: SidebarMachineScope) {
        chosenScope = saved
    }

    private var availableScope: SidebarMachineScope {
        guard GeneralConfig.current.machineTiles else { return .all }
        if case .machine(let id) = chosenScope, let activeMachine, activeMachine != id { return .all }
        return chosenScope.shown(after: scope, in: heads, isSidebarInUse: view.hasFocus || view.rowMenu.isOpen)
    }

    private func showScope(_ next: SidebarMachineScope, _ change: () -> Void) {
        guard next != scope else { return change() }
        let forward = tileOrder(of: next) > tileOrder(of: scope)
        view.slidingList(forward: forward) {
            scope = next
            change()
        }
    }

    // A machine that is gone sorts last, so the list it leaves for All Machines still slides back.
    private func tileOrder(of scope: SidebarMachineScope) -> Int {
        guard case .machine(let id) = scope else { return 0 }
        return (heads.firstIndex { $0.machine == id } ?? heads.count) + 1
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
        activeMachine = active.map(\.machineID)
        let previous = heads
        heads = Self.heads(of: order, machines: machines, newerLayout: newerLayout)
        #if DEBUG
            heads = SidebarFakeMachines.adding(to: heads)
        #endif
        showScope(availableScope) {
            renderEntries(
                of: order, workspaces: workspaces, active: active, machines: machines, headsChanged: heads != previous)
        }
    }

    private func renderEntries(
        of order: WorkspaceOrder, workspaces: [WorkspaceController], active: WorkspaceController?,
        machines: [TerminalKit.Machine], headsChanged: Bool
    ) {
        if headsChanged { renderAgents(agents) }
        let byID = Dictionary(uniqueKeysWithValues: workspaces.map { ($0.id, $0) })
        let offline = Set(machines.filter(\.state.isOffline).map(\.id))
        let next = order.sections.flatMap { section in
            section.entries.compactMap { entry in
                var row = self.entry(entry, on: section.machine, byID, active)
                row?.isOffline = section.machine.map(offline.contains) == true
                return row
            }
        }
        let foldersChanged = next.compactMap(\.folder) != entries.compactMap(\.folder)
        self.order = order
        entries = next
        renderRows()
        if foldersChanged { refreshBranches() }
    }

    private func entry(
        _ entry: WorkspaceEntry, on machine: String?, _ byID: [WorkspaceID: WorkspaceController],
        _ active: WorkspaceController?
    ) -> SidebarEntry? {
        switch entry {
        case .workspace(let id), .worktree(let id):
            guard let workspace = byID[WorkspaceID(listed: id)] else { return nil }
            let kind = workspace.origin.map(SidebarEntry.Kind.worktree) ?? .workspace
            return SidebarEntry(
                row: .workspace(workspace.id), kind: kind, name: workspace.name, pinnedName: workspace.pinnedName,
                folder: workspace.folder, number: nil, isActive: workspace === active,
                isConfigured: workspace.isConfigured, isWorktreeRemoved: workspace.isWorktreeRemoved,
                machine: machine)
        case .ghost(let worktree):
            guard let parent = byID[WorkspaceID(listed: worktree)]?.origin?.parent else { return nil }
            return SidebarEntry(
                row: .ghost(parent.path.standardizedFileURL.path, machine: machine), kind: .ghost,
                name: parent.title, pinnedName: nil, folder: nil, number: nil, isActive: false, isConfigured: true,
                isWorktreeRemoved: false, machine: machine)
        }
    }

    func beginRename(_ id: WorkspaceID, placeholder: String, onSubmit: @escaping (String) -> Void) {
        let row = SidebarRowID.workspace(id)
        guard let entry = entries.first(where: { $0.row == row }) else { return }
        if !scope.includes(entry.machine) {
            showScope(.all) {
                renderRows()
                renderAgents(agents)
            }
        }
        if scope == .all, let head = heads.first(where: { $0.machine == entry.machine }), let key = head.foldKey,
            folds.isFolded(key, state: head.state)
        {
            folds.setFolded(false, key, state: head.state)
        }
        if !isShown { reveal() }
        guard isShown else { return }
        view.beginRename(row, placeholder: placeholder, onSubmit: onSubmit)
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
            let chord = CommandCatalog.spec(for: .command(.createWorktree)).shortcut
            let picker = CommandCatalog.spec(for: .command(.toggleWorkspacePicker)).shortcut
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
        if let row = (visible.first(where: \.isActive) ?? visible.first)?.row, view.focusRow(row) { return }
        if let tile = view.machineViews.focusStop { view.window?.makeFirstResponder(tile) }
    }

    func refreshBranches() {
        let folders = Set(entries.filter { $0.machine == nil }.compactMap(\.folder?.standardizedFileURL))
            .subtracting(branchProbes.keys)
        for folder in folders {
            branchProbes[folder] = probeBranch(folder) { [weak self] in
                self?.landBranchProbe(folder)
            }
        }
    }

    // The cache is shared with other windows, the picker and Settings, so change is judged against these rows.
    private func landBranchProbe(_ folder: URL) {
        branchProbes[folder] = nil
        if rowItems(skipping: foldedMachines) != renderedRows { renderRows() }
    }

    // Sections show once a second machine exists. With one, the sidebar is the Workspaces section alone.
    private static func heads(
        of order: WorkspaceOrder, machines: [TerminalKit.Machine], newerLayout: Set<String>
    ) -> [SidebarSectionItem] {
        guard order.sections.count > 1 else { return [.thisMacAlone(rows: [])] }
        let byID = Dictionary(machines.map { ($0.id, $0) }) { first, _ in first }
        return order.sections.map { section in
            let listed = section.machine.flatMap { byID[$0] }
            let foldKey = order.foldKey(for: section, listed: listed)
            let name =
                section.machine.map { MachineNames.name($0, listed: machines) } ?? SidebarSectionItem.thisMacName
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

    private var foldedMachines: Set<String?> {
        if case .machine(let id) = scope { return Set(heads.map(\.machine)).subtracting([id]) }
        var folded: Set<String?> = []
        for head in heads {
            if let key = head.foldKey, folds.isFolded(key, state: head.state) { folded.insert(head.machine) }
        }
        return folded
    }

    private func rowItems(skipping folded: Set<String?>) -> [SidebarRowItem] {
        let numbers = Dictionary(
            uniqueKeysWithValues: order.navigableWorkspaces(skipping: folded).enumerated().map { ($1, $0 + 1) })
        return entries.map { entry in
            var numbered = entry
            if case .workspace(let id) = entry.row {
                numbered.number = numbers[id]
                numbered.agentState = waitingStates[id]
            } else {
                numbered.number = nil
            }
            return numbered.rowItem()
        }
    }

    private func renderRows() {
        let folded = foldedMachines
        renderedRows = rowItems(skipping: folded)
        let rowsByMachine = Dictionary(grouping: zip(entries, renderedRows)) { $0.0.machine }
        let useHeading = scope != .all && GeneralConfig.current.machineTileTitles
        view.render(
            heads.filter { scope.includes($0.machine) }.map { head in
                let rows = rowsByMachine[head.machine]?.map(\.1) ?? fakeRows(on: head.machine)
                let isBare = scope != .all && rows.isEmpty && (head.state ?? .connected) == .connected
                return SidebarSectionItem(
                    machine: head.machine, title: useHeading ? SidebarSectionItem.workspacesTitle : head.displayTitle,
                    foldKey: scope == .all ? head.foldKey : nil,
                    isFolded: scope == .all && folded.contains(head.machine),
                    state: head.state, addsWorkspace: head.addsWorkspace,
                    notice: head.notice ?? (isBare ? SidebarSectionItem.noWorkspacesText : nil), action: head.action,
                    rows: rows)
            })
        var leadRows: [SidebarRowItem] = []
        var headings: [Int: String] = [:]
        for head in heads {
            let rows =
                rowsByMachine[head.machine].map { $0.map(\.1).filter { !$0.isLabel } } ?? fakeRows(on: head.machine)
            if heads.count > 1, !rows.isEmpty { headings[leadRows.count] = head.displayTitle }
            leadRows += rows
        }
        lead.setItems(leadRows, headings: headings)
        renderLead()
    }

    private func renderLead() {
        guard let active = entries.first(where: \.isActive) else {
            guard case .machine(let id) = scope else { return }
            lead.setMachineName(machineTitle(id))
            return applyLeadWidth()
        }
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

    var machineNames: [(id: String?, name: String)] { heads.map { (id: $0.machine, name: $0.displayTitle) } }

    func renderAgents(_ items: [SidebarAgentItem]) {
        agents = items
        let waiting = SidebarAgentItem.waitingStates(in: items)
        if waiting != waitingStates {
            waitingStates = waiting
            renderRows()
        }
        #if DEBUG
            let available = items + SidebarFakeMachines.agents
        #else
            let available = items
        #endif
        view.machineViews.render(GeneralConfig.current.machineTiles ? heads : [], scope: scope, agents: available)
        let shown = scope.agents(in: available)
        let machines = machineNames.filter { scope.includes($0.id) }
        let states = Set(AttentionTone.allCases).subtracting(hiddenStates)
        let processes = GeneralConfig.current.agentProcesses
        let groups: [AgentGroups.Group]
        if groupsAgentsByMachine || machines.count < 2 {
            groups = AgentGroups.make(shown, machines: machines)
                .map { group in
                    AgentGroups.Group(
                        machine: group.machine, heading: group.heading,
                        items: AgentGroups.filtered(group.items, states: states, processes: processes))
                }
                .filter { !$0.items.isEmpty }
        } else {
            let listed = AgentGroups.filtered(shown, states: states, processes: processes)
            let named = AgentGroups.prioritized(listed, machines: machines)
            groups = named.isEmpty ? [] : [AgentGroups.Group(machine: nil, heading: nil, items: named)]
        }
        view.renderAgents(
            groups,
            folded: Set(groups.map { $0.machine ?? SidebarFolds.thisMac }.filter { agentFolds.isFolded($0) }),
            note: groups.isEmpty && !shown.isEmpty ? Self.nothingShown : nil)
        view.agentFilter.refresh(agentFilterSections())
    }

    // `toggleAgentFilter` counts rows across these sections in this order. Group by Machine shows once a second machine
    // exists, since one machine's list has no machine sections to drop.
    private func agentFilterSections() -> [SidebarFilterMenu.Section] {
        let states = AttentionTone.allCases.map { state in
            CheckboxDropdownItem(title: state.accessibilityName, isChecked: !hiddenStates.contains(state))
        }
        let processes = [
            CheckboxDropdownItem(title: "Agent Processes", isChecked: GeneralConfig.current.agentProcesses)
        ]
        let kinds = [
            SidebarFilterMenu.Section(title: "Status", items: states),
            SidebarFilterMenu.Section(title: "Processes", items: processes),
        ]
        guard scope == .all, heads.count > 1 else { return kinds }
        let view = [CheckboxDropdownItem(title: "Group by Machine", isChecked: groupsAgentsByMachine)]
        return kinds + [SidebarFilterMenu.Section(title: "View", items: view)]
    }

    func toggleAgentFilter(at index: Int) {
        if AttentionTone.allCases.indices.contains(index) {
            let state = AttentionTone.allCases[index]
            if hiddenStates.remove(state) == nil { hiddenStates.insert(state) }
            return renderAgents(agents)
        }
        if index > AttentionTone.allCases.count {
            groupsAgentsByMachine.toggle()
            return renderAgents(agents)
        }
        AppConfig.write {
            let value = GeneralConfig.current.agentProcesses ? "false" : "true"
            return { try ConfigWriter.apply(scalars: ["agent-processes": value], configRoot: $0) }
        } completion: { [weak self] result in
            if case .failure(let error) = result {
                Log.warning("Sidebar: couldn't write agent-processes: \(error.localizedDescription)", category: .config)
            } else if let self {
                self.renderAgents(self.agents)
            }
        }
    }

    private static let nothingShown = "No agents match the filter."

    private func fakeRows(on machine: String?) -> [SidebarRowItem] {
        #if DEBUG
            SidebarFakeMachines.rows(on: machine) ?? []
        #else
            []
        #endif
    }

    func markShownAgent(_ shown: SurfaceID?) {
        if let shown, floatFocusReturn?.surface != shown { floatFocusReturn = nil }
        view.markShownAgent(shown)
    }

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
        if heads.count > 1 {
            scope = availableScope
            renderRows()
            renderAgents(agents)
        }
        applyLeadWidth()
        if !isSliding { tabBarLeading?.constant = tabBarPull }
        canvasOffset?.constant = canvasGap
        view.reapplyWindowButtonStrip()
        column.placeToggle(for: GeneralConfig.current.tabBarPosition)
        collapsedToggleLeading?.constant = collapsedToggleInset
        moveWindowButtons(animated: false)
    }

    var updateButtonForTesting: IconButton { updateButton }

    #if DEBUG
        var branchProbesSettledForTesting: Bool { branchProbes.values.allSatisfy(\.isSettledForTesting) }
    #endif
}
