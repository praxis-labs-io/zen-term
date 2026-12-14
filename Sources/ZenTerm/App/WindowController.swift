import AgentSetup
import AppKit
import AppLog
import ControlProtocol
import LayoutKit
import PageKit
import PaneKit
import ServerKit
import TabKit
import TerminalKit
import WorktreeKit

@MainActor
final class WindowController: NSObject, KeyTarget, OrphanAdopter, UpdateDisplay {
    let window: HostWindow

    private(set) var workspaces: [WorkspaceController] { didSet { onLayoutChanged?() } }
    private(set) var activeWorkspace: WorkspaceController
    private var nextWorkspaceID = 2
    let terminalServer: TerminalServer?
    private var nextTabID = 1

    // `TabID`s are unique only within a window, so notification identity pairs this with the tab id.
    let windowID: Int
    private static var nextWindowID = 1

    private let container = NSView()
    private let canvasHost = NSView()
    private let tint = NSView()
    // Built on first use so the stack mounts above the canvas; not `lazy`, so re-insetting can't construct one.
    private(set) var builtToasts: ToastPresenter?
    var toasts: ToastPresenter {
        if let builtToasts { return builtToasts }
        let presenter = ToastPresenter(
            host: container, below: modal?.overlay ?? forms.confirmCard, floor: floatArea.bottomAnchor,
            topInset: Self.toastTopInset,
            trailingInset: Self.toastTrailingInset, dismissAfter: GeneralConfig.current.toastDuration,
            isPresent: { [weak self] in self.map { Self.isPresent($0.window) } ?? true }, clock: Self.clock)
        builtToasts = presenter
        return presenter
    }

    private static let toastTopInset = ChromeMetrics.windowGutter + ChromeMetrics.Spacing.s12
    private static let toastTrailingInset = ChromeMetrics.windowGutter + ChromeMetrics.Spacing.s12

    func showToast(_ content: ToastContent) { toasts.show(content) }

    private var fontSizeCard: FontSizeCard?
    private var fontSizeDismissal: DispatchWorkItem?

    func showFontSize(_ text: String) {
        if let card = fontSizeCard {
            card.update(text: text)
            toasts.bringForward(card: card)
        } else {
            let card = FontSizeCard(text: text)
            fontSizeCard = card
            toasts.present(card: card)
        }
        fontSizeDismissal?.cancel()
        let dismissal = DispatchWorkItem { [weak self] in self?.dismissFontSizeCard() }
        fontSizeDismissal = dismissal
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.Linger.readout, execute: dismissal)
    }

    private func dismissFontSizeCard() {
        guard let card = fontSizeCard else { return }
        fontSizeCard = nil
        fontSizeDismissal = nil
        toasts.remove(card: card)
    }

    // Separate from `applyAppearance`: once a surface has an explicit size, libghostty stops applying config reloads to its font.
    func applySessionFontSize() {
        for surface in allTerminalSurfaces { surface.setFontSize(SessionFontSize.points) }
    }

    var allTerminalSurfaces: [TerminalSurface] {
        workspaces.flatMap(\.allSurfaces) + floats.allSurfaces
    }

    // Every surface, not only visible ones: a surface that took a press is owed its release wherever it went.
    func modifiersDidChange(_ event: NSEvent) {
        for surface in allTerminalSurfaces { surface.modifiersDidChange(event) }
    }

    func exportDiagnostics() {
        DiagnosticsExport.run(over: window, directStarts: terminalServer?.directStartsReport) { [weak self] in
            self?.showToast($0)
        }
    }

    // Lazy so `container`, `tabBar` and the tab machinery exist before its closures run.
    private(set) lazy var floats: ToolFloatController = {
        let controller = ToolFloatController(
            presentOverlay: { [weak self] overlay in self?.presentWindowFloat(overlay) },
            sessionCWD: { [weak self] in self?.activeController?.sessionCWD },
            sessionMachine: { [weak self] in self?.activeController?.machine() ?? .thisMac },
            servesSurface: { [weak self] in self?.terminalServer?.serves($0) == true },
            yieldFocus: { [weak self] in
                self?.endModes()
                self?.activeController?.yieldFocusToFloat()
            },
            restoreFocus: { [weak self] in self?.focusActive() },
            currentTabID: { [weak self] in self?.activeWorkspace.activeID },
            startShell: { [weak self] tool, surface, id, launch, served in
                guard let self else { return surface.start(launch) }
                guard served else { return self.paneLauncher.startDirect(surface, launch) }
                self.paneLauncher.start(
                    labels: ServerLabel.forTool(
                        tool, tab: self.activeController?.key, workspace: self.activeWorkspace.key)
                )(surface, id, launch, [:])
            })
        controller.onStateChanged = { [weak self] in
            guard let self else { return }
            self.window.floatCoversPanes = self.floats.coversPanes
            self.attentionCoordinator.renderDock()
            self.sidebar.markShownAgent(self.shownSurface)
        }
        controller.onFocusChanged = { [weak self] in self?.syncWindowFocus() }
        controller.onRequestToast = { [weak self] content in self?.toasts.show(content) }
        controller.onToolMissing = { [weak self] in self?.toasts.showDismissible($0) }
        controller.onProgress = { [weak self] surface, progress in
            self?.attentionCoordinator.progressChanged(surface: surface, progress: progress)
        }
        controller.onProgramStatus = { [weak self] surface, status in
            self?.attentionCoordinator.programStatusChanged(surface: surface, status: status)
        }
        controller.onTitle = { [weak self] surface, title in
            self?.attentionCoordinator.titleChanged(surface: surface, title: title)
        }
        controller.onSurfaceRegistered = { [weak self] surface, tab in
            self?.attentionCoordinator.register(surface, tab: tab)
        }
        controller.onSurfaceReleased = { [weak self] surface in
            self?.attentionCoordinator.release([surface])
        }
        controller.onProgramLaunched = { [weak self] surface, command in
            self?.attentionCoordinator.programLaunched(surface, command)
        }
        controller.onShown = { [weak self] surface in self?.attentionCoordinator.surfaceShown(surface) }
        controller.onNotification = { [weak self] surface, n, spec, owner in
            self?.attentionCoordinator.floatNotified(surface: surface, n, from: spec, owner: owner)
        }
        controller.onSurfaceEvent = { [weak self] surface, event in self?.report(surface, event) }
        controller.paneHeaderContent = { [weak self] id, surface in self?.floatPaneHeader(id, surface) }
        controller.program = { [weak self] id, surface in self?.attentionCoordinator.program(id, surface) }
        controller.onHeaderClose = { [weak self] in self?.requestCloseFloat() }
        return controller
    }()

    private func floatPaneHeader(_ id: SurfaceID, _ surface: TerminalSurface) -> PaneHeader.Content? {
        guard let found = pane(where: { $0.surfaceID == id }) else { return nil }
        return PaneIdentity.header(
            named: found.pane.record.name, running: attentionCoordinator.program(id, surface), directory: found.pane.cwd
        )
    }

    private func requestCloseFloat() {
        if let pane = floats.shownPaneSurface { return requestClose(agent: pane, refusing: .closeFloat) }
        guard floats.activeFloatIsBusy else { return floats.endActive() }
        forms.presentConfirm(CloseWarning.prompt(closing: .float, naming: [])) { [weak self] in
            self?.floats.endActive()
        }
    }

    // Always laid out, so a float pane opened in a tab that is not showing sizes to the card it will show in.
    private let floatArea = NSLayoutGuide()
    var floatPaneSize: NSSize { floatArea.frame.size }

    let tabBar: TabBarView
    let dock: ToggleDock
    let sidebar: SidebarController
    private var mountedCanvas: NSView?
    private var focusReturn: SidebarFocusStop?
    private var windowIsKey = true
    private var activeCanvasSlides = 0
    private let horizontalSlideFade = EdgeFade(axis: .horizontal)
    private let verticalSlideFade = EdgeFade(axis: .vertical)
    static let slideFadeDepth = ChromeMetrics.Spacing.s8

    // `tab` is the tab a card acts on, when that can be a tab other than the showing one.
    private(set) var modal: (overlay: ModalOverlay, kind: ModalKind, tab: TabID?)?

    weak var keybindCapturer: KeybindCapturing?

    weak var keyModeHost: KeyModeHosting?

    let scrollMode = ScrollModeController()

    lazy var search = SearchController(scrollMode: scrollMode, clock: Self.clock)

    // A palette pick reaches `handle` directly, past `AppDelegate.route`, so app-global chords come back through here.
    var onAppGlobalCommand: ((KeyInterceptor.ReservedChord) -> Void)?

    var onClosedByRemovalAtPath: ((URL) -> ClosedByRemoval)?

    var isWorkspaceOpenInAnotherWindow: ((URL) -> Bool)?

    // A pane's children can sit in any window, since `pane.run` places a child wherever its `pane` is.
    var appWindows: (() -> [WindowController])?

    var revealWorkspaceInAnotherWindow: ((URL) -> Bool)?

    var listMachines: (() -> [TerminalKit.Machine])?
    private let pageFolders: PageFolderServer?
    private(set) lazy var offline = OfflineMachineGate(
        machines: { [weak self] in self?.listMachines?() ?? [] }, show: { [weak self] in self?.toasts.show($0) })
    var newerLayoutMachines: (() -> Set<String>)?

    var machineActions: (() -> MachineFormOverlay.Actions?)?

    var openWorkspacesElsewhere: (() -> [RunningWorkspace])?

    var onOpenWorkspacesChanged: (() -> Void)?

    var onLayoutChanged: (() -> Void)?

    func layout(address: (TerminalSurface) -> String?, where included: (WorkspaceController) -> Bool = { _ in true })
        -> [LayoutDocument.Workspace]
    {
        controlCoordinator.layout(address: address, where: included)
    }

    var revealWorkspaceElsewhere: ((Int, WorkspaceID) -> Bool)?

    var worktreeRemovals = WorktreeRemovalTracker()

    var keepAwake: KeepAwake?
    var clipboardPaste: ClipboardPaste?
    var remoteFileOpener: RemoteFileOpener?
    var frameMemory: WindowFrameMemory?
    var updateFlow: UpdateFlow? {
        didSet {
            showUpdateCard(nil)
            showCollapsedUpdateStatus(nil)
            closeUpdateNotes()
            updatePresenter = updateFlow.map {
                UpdatePresenter(flow: $0, display: self, openLink: { NSWorkspace.shared.open($0) })
            }
        }
    }
    private var updatePresenter: UpdatePresenter?
    private var modalDim: ModalDimView?
    private var keepAwakeMenu: KeepAwakeMenu?
    var onWorkingAgentsChanged: (() -> Void)?

    var agentSetupOffer: AgentSetupOffer?

    func tabCount(atPath path: URL) -> Int { controlCoordinator.tabsClosing(atPath: path).count }

    func closedByRemoval(atPath path: URL) -> ClosedByRemoval { controlCoordinator.closedByRemoval(atPath: path) }

    // An open card keeps the keyboard: the picker is where the user watches the removal.
    func closeTabs(atPath path: URL, by closer: TerminalCloser) {
        let card = modal?.overlay
        for id in allTabIDs where controlCoordinator.isClosedByRemoval(id, atPath: path) {
            closeTab(id, dismissingModal: false, by: closer)
        }
        if let card, modal?.overlay === card { card.focusInitialResponder() }
    }

    private(set) lazy var forms = WindowFormsCoordinator(owner: self)
    private(set) lazy var attentionCoordinator = WindowAttentionCoordinator(owner: self)
    private(set) lazy var controlCoordinator = WindowControlCoordinator(owner: self, reattachments: reattachments)

    var isConfirmOpen: Bool { forms.isConfirmOpen }
    var isModalOverlayOpen: Bool { modal != nil }

    // Polled because shells report cwd without OSC 7, so a `cd` sends no event.
    private var stopTitlePoll: MainClock.Cancel?

    private var configObserver: NSObjectProtocol?
    /// Raises the window holding the agent that has waited longest and lands on it. False when it has gone.

    var onClosed: (() -> Void)?
    var onWillTearDown: (() -> Bool)?
    var serverKeepingWorkOnClose: (() -> TerminalServer?)?

    private(set) var didTearDown = false

    var sessionCWD: URL? { activeController?.sessionCWD }
    var focusedPaneIsVim: Bool { !sidebar.hasFocus && activeController?.focusedPaneIsVim == true }

    var isToolFloatOpen: Bool { floats.isOpen }

    var isRepoPickerOpen: Bool { modal?.kind == .repoPicker }

    func modalOwns(_ chord: Chord) -> Bool { modal?.overlay.owns(chord) == true }

    func passesThrough(
        _ chord: Chord, as action: KeyInterceptor.ReservedChord, firstResponder: NSResponder?
    ) -> Bool {
        if TextEditingChords.owns(chord, firstResponder: firstResponder) { return true }
        if modalOwns(chord) { return true }
        if case .peekSidebar = action, !canPeekSidebar { return true }
        if PickerChordGuard.shouldPassThrough(
            action: action, repoPickerIsOpen: isRepoPickerOpen, sidebarHasFocus: isSidebarFocused)
        {
            return true
        }
        return NavGuard.shouldPassThrough(
            chord: chord, action: action, focusedPaneIsVim: focusedPaneIsVim, toolFloatIsOpen: isToolFloatOpen)
    }

    var isSidebarFocused: Bool { sidebar.hasFocus }

    private var canPeekSidebar: Bool { !sidebar.edgeReveal.isSuppressed() }

    private var activeFloatName: String? {
        floats.activeID.flatMap(ToolFloatCatalog.byID)
            .map { $0.title.replacingOccurrences(of: "Open ", with: "") }
    }

    private var shownFloatPaneName: String? {
        guard let shown = floats.shownPaneSurface else { return nil }
        return allTabControllers.lazy.flatMap(\.paneHandles).first { $0.surfaceID == shown }.map(CloseWarning.paneName)
    }

    private var floatBlockToasts = ToastThrottle<Bool>()

    private func toastFloatBlocked() {
        guard floatBlockToasts.allows() else { return }
        let isPane = floats.shownPaneSurface != nil
        toasts.show(Self.floatBlockedToast(isPane: isPane, name: isPane ? shownFloatPaneName : activeFloatName))
    }

    private var noNewWorktreeToasts = ToastThrottle<SidebarController.NewWorktreeRefusal>()

    private func toastNoNewWorktree(_ refusal: SidebarController.NewWorktreeRefusal) {
        guard let toast = Self.newWorktreeRefusedToast(refusal, throttle: &noNewWorktreeToasts) else { return }
        toasts.show(toast)
    }

    var activeController: TabController? { activeWorkspace.activeController }

    var activeTabIDs: [TabID] { activeWorkspace.tabIDs }

    var allTabIDs: [TabID] { workspaces.flatMap(\.tabIDs) }

    var allTabControllers: [TabController] { workspaces.flatMap(\.controllers) }

    func workspace(of id: TabID) -> WorkspaceController? { controlCoordinator.workspace(of: id) }

    private func workspace(holding surface: SurfaceID) -> WorkspaceController? {
        attentionCoordinator.registeredTab(for: surface).flatMap(workspace(of:))
    }

    func controller(_ id: TabID) -> TabController? { workspace(of: id)?.controller(id) }

    func title(of id: TabID) -> String { workspace(of: id)?.title(id) ?? "shell" }

    init(
        contentRect: NSRect, initialCWD: URL?, terminalServer: TerminalServer? = nil, sidebarDocked: Bool? = nil,
        pageFolders: PageFolderServer? = PageFolders.shared
    ) {
        self.terminalServer = terminalServer
        self.pageFolders = pageFolders
        window = HostWindow(contentRect: contentRect)
        windowID = WindowController.nextWindowID
        WindowController.nextWindowID += 1
        let firstID = TabID(1)
        let firstWorkspace = WorkspaceController(
            id: WorkspaceID(raw: 1), isConfigured: false, name: nil,
            folder: initialCWD ?? ShellLaunch.defaultCWD, firstTab: firstID)
        workspaces = [firstWorkspace]
        activeWorkspace = firstWorkspace
        var onSelect: (TabID) -> Void = { _ in }
        var onClose: (TabID) -> Void = { _ in }
        var onRename: (TabID) -> Void = { _ in }
        var directoryOf: (TabID) -> URL? = { _ in nil }
        var onNewTab: () -> Void = {}
        tabBar = TabBarView(
            onSelect: { onSelect($0) },
            onClose: { onClose($0) },
            onRename: { onRename($0) },
            directory: { directoryOf($0) })
        var onPalette: () -> Void = {}
        var onSettings: () -> Void = {}
        var onToggleSidebar: () -> Void = {}
        var onActivateRow: (SidebarRowID) -> Void = { _ in }
        var onNewWorktree: (SidebarRowID) -> Void = { _ in }
        var onCloseWorkspace: (WorkspaceID) -> Void = { _ in }
        var onRenameWorkspace: (WorkspaceID) -> Void = { _ in }
        var onNewWorkspace: () -> Void = {}
        var onBottom: () -> Void = {}
        var onRight: () -> Void = {}
        var onToolFloat: (ToolFloat) -> Void = { _ in }
        dock = ToggleDock(
            onNewTab: { onNewTab() },
            onBottom: { onBottom() },
            onRight: { onRight() },
            toolFloats: ToolFloatCatalog.userDefined, onToolFloat: { onToolFloat($0) },
            hiddenButtons: GeneralConfig.current.hiddenToolbarButtons)
        sidebar = SidebarController(
            onPalette: { onPalette() }, onSettings: { onSettings() }, onToggle: { onToggleSidebar() },
            onActivate: { onActivateRow($0) }, onNewWorktree: { onNewWorktree($0) },
            onRenameWorkspace: { onRenameWorkspace($0) }, onCloseWorkspace: { onCloseWorkspace($0) },
            onAdd: { onNewWorkspace() }, docked: sidebarDocked, revealClock: Self.clock)
        super.init()
        nextTabID = 2

        onSelect = { [weak self] in self?.select($0) }
        onClose = { [weak self] in self?.requestCloseTab($0) }
        onRename = { [weak self] in self?.openRenameTab($0) }
        directoryOf = { [weak self] id in self?.workspace(of: id)?.controller(id)?.focusedCWD }
        onNewTab = { [weak self] in self?.newTab() }
        onPalette = { [weak self] in self?.handle(.toggleCommandPalette) }
        onSettings = { [weak self] in self?.handle(.openSettings) }
        onToggleSidebar = { [weak self] in self?.handle(.toggleSidebar) }
        sidebar.onLeave = { [weak self] in self?.restoreFocusToActive() }
        sidebar.onFocusChanged = { [weak self] in
            self?.syncWindowFocus()
            self?.sidebar.edgeReveal.recheck()
        }
        sidebar.isPinnedExternally = { [weak self] in self?.isConfirmOpen ?? false }
        sidebar.onRevealChanged = { [weak self] in
            guard let self else { return }
            if !sidebar.isShown { keepAwakeMenu?.close() }
            syncWindowFocus()
        }
        sidebar.onMoveWindowButtons = { [weak self] in
            self?.window.moveWindowButtons(to: $0, visible: $1, animated: $2)
        }
        sidebar.onFocusYield = { [weak self] in self?.captureFocusReturn() }
        sidebar.onFocusRestore = { [weak self] in self?.restoreFocusToActive() }
        sidebar.edgeReveal.isSuppressed = { [weak self] in
            guard let self else { return true }
            return sidebar.isDocked || isModalOverlayOpen || isToolFloatOpen || !windowIsKey
                || NSEvent.pressedMouseButtons != 0 || sidebar.lead.isPopoverOpen
        }
        sidebar.onLeadListOpened = { [weak self] in self?.syncWindowFocus() }
        onActivateRow = { [weak self] in self?.activateFromSidebar($0) }
        onNewWorktree = { [weak self] in self?.forms.createWorktreeFromSidebar($0) }
        onCloseWorkspace = { [weak self] in self?.requestCloseWorkspace(id: $0) }
        onRenameWorkspace = { [weak self] in self?.openRenameWorkspace($0) }
        sidebar.onJump = { [weak self] in self?.attentionCoordinator.toggleAgentRow($0) }
        sidebar.onOpenUpdate = { [weak self] in self?.updatePresenter?.openNotes() }
        sidebar.onMachineAction = { [weak self] in self?.forms.runPaletteAction(.machine($0)) }
        sidebar.onCloseAgent = { [weak self] in self?.requestClose(agent: $0) }
        onNewWorkspace = { [weak self] in self?.handle(.newWorkspace) }
        sidebar.onAddOnMachine = { [weak self] in self?.openWorkspace(on: $0, config: nil) }
        onBottom = { [weak self] in self?.handle(.toggleBottomDrawer) }
        onRight = { [weak self] in self?.handle(.toggleRightDrawer) }
        onToolFloat = { [weak self] spec in self?.handle(.toggleToolFloat(spec.id)) }

        firstWorkspace.setController(makeController(cwd: initialCWD, in: firstWorkspace), for: firstID)

        layoutContainer()
        yieldSidebarIfNarrow()
        window.delegate = self
        window.paneFloorSize = { [weak self] in self?.activeController?.windowSizeHoldingPaneFloors(from: $0) }
        window.onPress = { [weak self] in self?.markUsed() }
        wireModes()
        attentionCoordinator.observeChanges()

        configObserver = NotificationCenter.default.addObserver(
            forName: .configDidChange, object: nil, queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self else { return }
                let change = ConfigChange.from(note)

                if change.contains(.theme) || change.contains(.chromeLayout) {
                    self.tint.layer?.backgroundColor =
                        Theme.current.chrome.backdropTint.cgColor
                }
                if change.contains(.chromeLayout) {
                    self.window.reapplyWindowChrome()
                    self.sidebar.reapplyChromeLayout()
                    for controller in self.allTabControllers { controller.reapplyChromeLayout() }
                    self.floats.applyHeaderShown()
                    self.attentionCoordinator.renderAgents()
                }
                if change.contains(.theme) {
                    TooltipPresenter.shared.dismiss()
                    LinkPreviewPresenter.shared.dismiss()
                }
                if change.contains(.toasts) {
                    self.builtToasts?.reapplyDuration(GeneralConfig.current.toastDuration)
                }
                if change.contains(.theme) || change.contains(.terminalBehavior) {
                    for surface in self.allTerminalSurfaces {
                        surface.applyAppearance(
                            theme: Theme.current.terminal, behavior: GeneralConfig.current.terminalBehavior)
                    }
                    self.applySessionFontSize()
                }
                if change.contains(.floats) {
                    self.floats.prune(against: ToolFloatCatalog.all)
                    self.dock.setToolFloats(ToolFloatCatalog.userDefined)
                    self.attentionCoordinator.renderDock()
                }
                if change.contains(.toolbarButtons) {
                    if GeneralConfig.current.hiddenToolbarButtons.contains(.keepAwake) { self.keepAwakeMenu?.close() }
                    self.sidebar.setHiddenButtons(GeneralConfig.current.hiddenToolbarButtons)
                    self.attentionCoordinator.renderDock()
                }
                if change.contains(.keymap) || change.contains(.floats) {
                    (self.modal?.overlay as? PaletteOverlay)?.reapplyKeymap()
                }
                if change.contains(.terminalBehavior) {
                    for host in self.panelHosts { host.reapplyTerminalBehavior() }
                    self.floats.reapplyTerminalBehavior()
                }
                if change.contains(.theme) || change.contains(.iconStyle) { self.reapplyThemeTrees() }
            }
        }
    }

    private var panelHosts: [PanelHostView] { allTabControllers.flatMap(\.panelHosts) }

    private func reapplyThemeTrees() {
        window.contentView?.reapplyThemeTree()
        for host in panelHosts where host.window == nil { host.reapplyThemeTree() }
    }

    private func layoutContainer() {
        guard let content = window.contentView else { fatalError("HostWindow has no content view") }

        let backdrop = NSVisualEffectView(frame: content.bounds)
        backdrop.material = .hudWindow
        backdrop.blendingMode = .behindWindow
        backdrop.state = .active
        backdrop.autoresizingMask = [.width, .height]
        content.addSubview(backdrop)

        tint.frame = content.bounds
        tint.wantsLayer = true
        tint.layer?.backgroundColor =
            Theme.current.chrome.backdropTint.cgColor
        tint.autoresizingMask = [.width, .height]
        content.addSubview(tint)

        container.frame = content.bounds
        container.autoresizingMask = [.width, .height]
        container.wantsLayer = true
        content.addSubview(container)

        tabBar.translatesAutoresizingMaskIntoConstraints = false
        dock.translatesAutoresizingMaskIntoConstraints = false
        canvasHost.translatesAutoresizingMaskIntoConstraints = false
        canvasHost.wantsLayer = true
        container.addSubview(canvasHost)
        container.addSubview(tabBar)
        container.addSubview(dock)
        sidebar.install(in: container, besideTabBar: tabBar)
        installFloatArea()
        sidebar.setHiddenButtons(GeneralConfig.current.hiddenToolbarButtons)
        NSLayoutConstraint.activate([
            canvasHost.leadingAnchor.constraint(equalTo: sidebar.edgeAnchor),
            canvasHost.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            canvasHost.topAnchor.constraint(equalTo: container.topAnchor),
            canvasHost.bottomAnchor.constraint(equalTo: tabBar.topAnchor),
            tabBar.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            tabBar.heightAnchor.constraint(equalToConstant: TabBarView.height),
            dock.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -ChromeMetrics.windowGutter),
            dock.centerYAnchor.constraint(equalTo: tabBar.chipBandCenterYAnchor),
            tabBar.trailingAnchor.constraint(equalTo: dock.leadingAnchor, constant: -ChromeMetrics.Spacing.s8),
        ])
    }

    private func toggleScrollMode() {
        if search.isEditing {
            search.enterScrollMode()
            return
        }
        if scrollMode.isActive {
            scrollMode.end()
            return
        }
        guard let target = modeTarget else { return }
        scrollMode.begin(surface: target.surface, panel: target.host)
    }

    private func toggleSearch() {
        guard let target = modeTarget else { return }
        let selected = target.surface.copySelection()
        search.begin(surface: target.surface, panel: target.host, seed: selected ?? "")
    }

    private func searchSelection() {
        guard let target = modeTarget else { return }
        guard let selected = target.surface.copySelection(),
            !selected.isEmpty
        else { return }
        search.begin(surface: target.surface, panel: target.host, seed: selected)
    }

    private var modeTarget: (surface: TerminalSurface, host: TerminalModeHost)? {
        if let shown = floats.shownTarget { return shown }
        guard let panel = activeController?.focusedScrollTarget else { return nil }
        return (panel.surface, panel.panel)
    }

    private func scrollFocusedPane(_ command: TerminalScroll) {
        modeTarget?.surface.scroll(command)
    }

    // Not the pasteboard: ghostty's `paste_from_selection` means the X11 selection clipboard, which macOS lacks.
    private func pasteSelection() {
        guard let target = modeTarget else { return }
        guard let selected = target.surface.copySelection(),
            !selected.isEmpty
        else { return }
        target.surface.paste(selected)
    }

    private func report(_ surface: TerminalSurface, _ event: SurfaceEvent) {
        switch event {
        case .scrollPosition(let position):
            scrollMode.report(position: position, from: surface)
            search.report(position: position, from: surface)
        case .selectionChanged:
            scrollMode.reportSelectionChange(from: surface)
        case .search(let event):
            search.handle(event, from: surface, panel: modeTarget?.host)
        case .recordLoaded:
            attentionCoordinator.renderAgents()
        case .openRemoteFile(let link):
            remoteFileOpener?.open(link) { [weak self] in self?.showToast($0) }
        }
    }

    private func endModes() {
        search.end()
        scrollMode.end()
    }

    private func wireModes() {
        scrollMode.onSearchWord = { [weak self] word in
            guard let target = self?.modeTarget else { return }
            self?.search.begin(surface: target.surface, panel: target.host, seed: word)
        }
        scrollMode.onActiveChanged = { [weak self] active in
            guard let self else { return }
            if !active { self.search.end() }
            self.updateModeHandler()
        }
        search.onActiveChanged = { [weak self] _ in self?.updateModeHandler() }
    }

    // Stands down while the find field holds focus, since `KeyInterceptor` runs ahead of the field editor.
    private func updateModeHandler() {
        let active = scrollMode.isActive || search.isActive
        keyModeHost?.modeHandler =
            active
            ? { [weak self] event in
                guard let self else { return false }
                if self.search.isEditing { return false }
                if self.search.handle(event) { return true }
                return self.scrollMode.handle(event)
            } : nil
        let holdsKeys = scrollMode.isActive || search.isEditing
        let floatHoldsMode = holdsKeys && floats.shownSurface != nil
        let tabHoldsMode = holdsKeys && !floatHoldsMode
        floats.setFocusedSurfaceRendersFocused(!floatHoldsMode)
        if let previous = modeRenderTarget, previous !== activeController {
            previous.setFocusedSurfaceRendersFocused(true)
        }
        modeRenderTarget = tabHoldsMode ? activeController : nil
        activeController?.setFocusedSurfaceRendersFocused(!tabHoldsMode)
    }

    private weak var modeRenderTarget: TabController?

    // Does not present the window: ordering it in and taking key belong to the caller, so tests stay off screen.
    func mountAndStart() {
        bindFirstControllerIfNeeded()
        mount(.instant)
        mountKeepAwake()
        activeController?.start()
        renderTabBar()
        window.contentView?.layoutSubtreeIfNeeded()
        stopTitlePoll = Self.clock.repeating(every: Self.titlePollInterval) { [weak self] in
            self?.refreshTitlesFromCWD()
        }
    }

    private func mountKeepAwake() {
        guard let keepAwake, keepAwakeMenu == nil else { return }
        keepAwakeMenu = KeepAwakeMenu(
            keepAwake: keepAwake, indicator: sidebar.footer.keepAwakeIndicator, clock: TimerClock(),
            onRefused: { [weak self] in self?.showToast(KeepAwakeToasts.refused($0)) },
            onActivityChanged: { [weak self] in self?.sidebar.setKeepAwakeActivity($0) })
        keepAwakeMenu?.onOpenChanged = { [weak self] isOpen in
            if isOpen { self?.endModes() }
            self?.sidebar.setHoverCovered(isOpen)
            if !isOpen { self?.restoreFocusToActive() }
        }
    }

    private func refreshTitlesFromCWD() {
        var changed = false
        for workspace in workspaces {
            for id in workspace.tabIDs {
                guard let c = workspace.controller(id) else { continue }
                let t = c.title
                if workspace.title(id) != t {
                    workspace.setTitle(t, for: id)
                    changed = true
                }
            }
        }
        if attentionCoordinator.tabProcessesChanged { changed = true }
        activeController?.refreshHeaders()
        floats.refreshHeader()
        if refreshWorkspaceNames() { changed = true }
        if changed { renderTabBar() }
        attentionCoordinator.refreshPolledAttention()
        checkForRemovedWorktrees()
        sidebar.refreshBranches()
    }

    private var shownWorkspaceNames: [WorkspaceID: [String?]] = [:]

    // A name follows the active tab's folder or another Mac's rename, and a worktree's picker row shows its pin.
    @discardableResult
    func refreshWorkspaceNames() -> Bool {
        let names = Dictionary(uniqueKeysWithValues: workspaces.map { ($0.id, [$0.name, $0.pinnedName]) })
        guard names != shownWorkspaceNames else { return false }
        shownWorkspaceNames = names
        forms.refreshOpenPicker()
        onOpenWorkspacesChanged?()
        return true
    }

    private var isCheckingForRemovedWorktrees = false

    private func checkForRemovedWorktrees() {
        let roots = workspaces.compactMap(\.worktreeOnThisMac?.path)
        guard !isCheckingForRemovedWorktrees, !roots.isEmpty else { return }
        isCheckingForRemovedWorktrees = true
        GitRepoStatus.removedWorktrees(among: roots, on: .thisMac) { [weak self] removed in
            self?.isCheckingForRemovedWorktrees = false
            self?.markRemovedWorktrees(removed)
        }
    }

    private func markRemovedWorktrees(_ removed: Set<URL>) {
        var changed = false
        for workspace in workspaces {
            guard let origin = workspace.origin, !worktreeRemovals.isRemoving(origin.path) else { continue }
            guard workspace.markWorktreeRemoved(among: removed) else { continue }
            changed = true
            if workspace.isWorktreeRemoved {
                presentWorktreeRemovedToast(for: workspace.id, named: origin.name)
            } else if let toast = worktreeRemovedToasts[workspace.id] {
                toasts.dismiss(toast)
            }
        }
        guard changed else { return }
        renderTabBar()
        forms.refreshOpenPicker()
        onOpenWorkspacesChanged?()
    }

    private var worktreeRemovedToasts: [WorkspaceID: ToastView] = [:]

    private func presentWorktreeRemovedToast(for id: WorkspaceID, named name: String) {
        let actions = Self.worktreeRemovedActions { [weak self] in
            guard let self, let toast = self.worktreeRemovedToasts[id] else { return }
            self.toasts.dismiss(toast)
            self.requestCloseWorkspace(id: id)
        }
        let toast = toasts.showSticky(Self.worktreeRemovedToast(name: name), actions: actions, showsClose: true)
        toast.onClose = { [weak self, weak toast] in toast.map { self?.toasts.dismiss($0) } }
        toast.onDismissed = { [weak self, weak toast] in
            guard let self, let toast, self.worktreeRemovedToasts[id] === toast else { return }
            self.worktreeRemovedToasts[id] = nil
        }
        worktreeRemovedToasts[id] = toast
    }

    isolated deinit {
        stopTitlePoll?()
    }

    private let reattachments = PaneReattachments()
    private(set) lazy var paneLauncher = PaneSurfaceLauncher(
        terminalServer: terminalServer, reattachments: reattachments,
        onProfileReady: { [weak self] in self?.attentionCoordinator.offerAgentSetup($0) })

    func agentSetupProfile(for surface: TerminalSurface?) -> AgentSetupOffer.Profile {
        paneLauncher.agentSetupProfile(for: surface)
    }

    func makeController(
        cwd: URL?, key: UUID = UUID(), in workspace: WorkspaceController, command: PaneProgram? = nil,
        config ws: Workspace? = nil, tab index: Int? = 0, restoring layout: LayoutDocument.Pane? = nil,
        focusedPane: Int = 0, mainPane: Int? = 0, page: PageLaunch? = nil
    ) -> TabController {
        let tab = index.flatMap { index in ws.flatMap { $0.tabs.indices.contains(index) ? $0.tabs[index] : nil } }
        let mainCommand =
            mainPane == nil ? nil : command ?? tab?.main.flatMap { $0 == "shell" ? nil : PaneProgram(command: $0) }
        let (id, machines) = (workspace.machineID, { [weak self] in self?.listMachines?() ?? [] })
        let c = TabController(
            key: key, initialCWD: cwd, initialCommand: mainCommand, env: ws?.env ?? [:], restoring: layout,
            focusedPane: focusedPane, mainPane: mainPane, backingScale: window.backingScaleFactor, initialPage: page,
            isToolFloatOpen: { [weak self] in self?.floats.isOpen ?? false },
            machine: { ShellMachine.on(id, among: machines()) },
            floatMachine: { ShellMachine.ofFloat(at: $0, inTabOn: id, among: machines()) },
            startSurface: paneLauncher.start(
                labels: ServerLabel.forPane(tab: key, workspace: workspace.key),
                rerun: MachineRecipes.rerun(tab: key, of: workspace)),
            pageFolders: pageFolders)
        c.takeRecipe(tab, at: index)
        c.pinnedTitle = tab?.name
        return c
    }

    func mintTabID() -> TabID {
        defer { nextTabID += 1 }
        return TabID(nextTabID)
    }

    func mintWorkspaceID() -> WorkspaceID {
        defer { nextWorkspaceID += 1 }
        return WorkspaceID(raw: nextWorkspaceID)
    }

    enum SlideEdge { case fromRight, fromLeft, fromBottom, fromTop }

    enum MountTransition {
        case instant
        case slide(from: SlideEdge)
    }

    private func mount(_ transition: MountTransition, then finished: @escaping () -> Void = {}) {
        guard let canvas = activeController?.view else {
            unmountCanvas()
            return finished()
        }
        activeController?.refreshHeaders()
        guard mountedCanvas !== canvas else {
            restoreFocusToActive()
            attentionCoordinator.renderDock()
            return finished()
        }
        let outgoing = mountedCanvas
        pinCanvas(canvas)
        if let outgoing {
            canvasHost.addSubview(canvas, positioned: .above, relativeTo: outgoing)
        }
        mountedCanvas = canvas
        onLayoutChanged?()
        restoreFocusToActive()
        attentionCoordinator.renderDock()

        switch transition {
        case .instant:
            outgoing?.removeFromSuperview()
            finished()
        case .slide(let edge):
            container.layoutSubtreeIfNeeded()
            beginCanvasSlide(from: edge)
            Motion.slideSwap(incoming: canvas, outgoing: outgoing, offset: slideOffset(from: edge)) { [weak self] in
                self?.detachIfInactive(outgoing)
                self?.endCanvasSlide()
                finished()
            }
        }
    }

    private func unmountCanvas() {
        restoreFocusToActive()
        mountedCanvas?.removeFromSuperview()
        mountedCanvas = nil
        attentionCoordinator.renderDock()
    }

    private func slideOffset(from edge: SlideEdge) -> CGVector {
        let width = canvasHost.bounds.width + Self.slideFadeDepth
        let height = canvasHost.bounds.height + Self.slideFadeDepth
        switch edge {
        case .fromRight: return CGVector(dx: width, dy: 0)
        case .fromLeft: return CGVector(dx: -width, dy: 0)
        case .fromBottom: return CGVector(dx: 0, dy: -height)
        case .fromTop: return CGVector(dx: 0, dy: height)
        }
    }

    private func beginCanvasSlide(from edge: SlideEdge) {
        activeCanvasSlides += 1
        canvasHost.layer?.mask = slideFade(crossing: edge).layer
    }

    private func slideFade(crossing edge: SlideEdge) -> EdgeFade {
        let bounds = canvasHost.bounds
        let depth = Self.slideFadeDepth
        switch edge {
        case .fromRight, .fromLeft:
            let reach = sidebar.isDocked ? depth : 0
            horizontalSlideFade.update(
                frame: CGRect(x: -reach, y: 0, width: bounds.width + reach, height: bounds.height), start: reach,
                end: 0)
            return horizontalSlideFade
        case .fromBottom, .fromTop:
            verticalSlideFade.update(
                frame: CGRect(x: 0, y: -depth, width: bounds.width, height: bounds.height + depth), start: depth,
                end: 0)
            return verticalSlideFade
        }
    }

    private func endCanvasSlide() {
        activeCanvasSlides = max(0, activeCanvasSlides - 1)
        if activeCanvasSlides == 0 { canvasHost.layer?.mask = nil }
    }

    private func detachIfInactive(_ canvas: NSView?) {
        guard let canvas, canvas !== mountedCanvas else { return }
        canvas.removeFromSuperview()
    }

    private func pinCanvas(_ canvas: NSView) {
        canvas.wantsLayer = true
        canvas.layer?.removeAllAnimations()
        canvas.layer?.transform = CATransform3DIdentity
        canvas.layer?.opacity = 1
        if canvas.superview === canvasHost {
            canvasHost.addSubview(canvas, positioned: .below, relativeTo: nil)
            return
        }
        canvas.translatesAutoresizingMaskIntoConstraints = false
        canvasHost.addSubview(canvas, positioned: .below, relativeTo: nil)
        NSLayoutConstraint.activate([
            canvas.leadingAnchor.constraint(equalTo: sidebar.canvasLeadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: canvasHost.trailingAnchor),
            canvas.topAnchor.constraint(equalTo: canvasHost.topAnchor),
            canvas.bottomAnchor.constraint(equalTo: tabBar.topAnchor, constant: -ChromeMetrics.footerGap),
        ])
    }

    private func closeFloatForTabChange() { floats.close() }

    private func focusActive() {
        if floats.isOpen {
            floats.refocus()
        } else if let activeController {
            activeController.restoreUnifiedFocus()
        }
    }

    private func captureFocusReturn() {
        focusReturn = sidebar.hasFocus ? sidebar.focusedStop : nil
    }

    private func returnFocusAfterOverlay() {
        let stop = focusReturn
        focusReturn = nil
        if let stop, sidebar.focusStop(stop) { return }
        restoreFocusToActive()
    }

    // An open card holds the keyboard until it closes, and closing it comes back through here.
    private func restoreFocusToActive() {
        if modal == nil, !isConfirmOpen { focusActive() }
        syncWindowFocus()
        if floats.isOpen { attentionCoordinator.answerFocusedAgent() }
    }

    // One surface reports focused: the focused one in the key window's active tab, as libghostty's own apprt does.
    private func syncWindowFocus() {
        let holdsKeyFocus = windowIsKey && !sidebar.hasFocus && !sidebar.lead.isPopoverOpen
        activeController?.setFocusBorderVisible(holdsKeyFocus && !sidebar.isRevealed)
        for controller in allTabControllers {
            controller.setHoldsKeyFocus(holdsKeyFocus && controller === activeController)
        }
        floats.setHoldsKeyFocus(holdsKeyFocus)
        sidebar.markShownAgent(shownSurface)
    }

    // Below `tabBar`, so the ⌘W guard toast fired over an open float stays visible.
    private func presentWindowFloat(_ overlay: NSView) {
        overlay.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(overlay, positioned: .below, relativeTo: tabBar)
        NSLayoutConstraint.activate([
            overlay.leadingAnchor.constraint(equalTo: floatArea.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: floatArea.trailingAnchor),
            overlay.topAnchor.constraint(equalTo: floatArea.topAnchor),
            overlay.bottomAnchor.constraint(equalTo: floatArea.bottomAnchor),
        ])
    }

    private func installFloatArea() {
        container.addLayoutGuide(floatArea)
        let gutter = ChromeMetrics.windowGutter
        NSLayoutConstraint.activate([
            floatArea.leadingAnchor.constraint(equalTo: sidebar.canvasLeadingAnchor, constant: gutter),
            floatArea.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -gutter),
            floatArea.topAnchor.constraint(equalTo: container.topAnchor, constant: gutter),
            floatArea.bottomAnchor.constraint(equalTo: tabBar.topAnchor, constant: -ChromeMetrics.footerGap),
        ])
    }

    private func dimWindow(under overlay: NSView) {
        let dim = ModalDimView()
        container.addSubview(dim, positioned: .below, relativeTo: overlay)
        NSLayoutConstraint.activate([
            dim.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            dim.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            dim.topAnchor.constraint(equalTo: container.topAnchor),
            dim.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        modalDim = dim
        dim.show()
    }

    var updateNotes: UpdateNotesOverlay? { modal?.overlay as? UpdateNotesOverlay }

    var updateCard: UpdateCardView? { sidebar.column.updateCard }

    func showUpdateCard(_ card: UpdateCardView?) { sidebar.column.showUpdateCard(card) }

    func showCollapsedUpdateStatus(_ state: UpdateCardView.State?) { sidebar.setUpdateStatus(state) }

    func presentUpdateNotes(_ overlay: UpdateNotesOverlay) {
        guard modal == nil else { return }
        presentModal(overlay, kind: .updateNotes)
    }

    func closeUpdateNotes() {
        guard modal?.kind == .updateNotes else { return }
        closeModal()
    }

    // At the front, above the toasts: a card owns the keyboard, so a notice on top of it reads as broken.
    private func presentWindowModal(_ overlay: NSView) {
        overlay.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(overlay)
        let gutter = ChromeMetrics.windowGutter
        NSLayoutConstraint.activate([
            overlay.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: gutter),
            overlay.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -gutter),
            overlay.topAnchor.constraint(equalTo: container.topAnchor, constant: gutter),
            overlay.bottomAnchor.constraint(equalTo: tabBar.topAnchor, constant: -ChromeMetrics.footerGap),
        ])
    }

    private func newTab() {
        addTab(cwd: ShellLaunch.newSessionCWD(focused: activeController?.sessionCWD))
    }

    private func addTab(cwd: URL?) {
        let workspace = activeWorkspace
        guard !offline.refuses(workspace, .openTab) else { return }
        closeModal()
        closeFloatForTabChange()
        select(openTab(in: workspace, cwd: cwd, command: nil), slideFrom: .fromRight)
    }

    private func openTab(
        in workspace: WorkspaceController, cwd: URL?, command: PaneProgram?, page: PageLaunch? = nil
    ) -> TabID {
        Log.info("tab opened", category: .tabs)
        let id = mintTabID()
        workspace.append(id)
        installController(id: id, in: workspace, cwd: cwd, command: command, config: nil, page: page)
        return id
    }

    private func installController(
        id: TabID, in workspace: WorkspaceController, cwd: URL?, command: PaneProgram? = nil, config: Workspace?,
        tab index: Int = 0, page: PageLaunch? = nil
    ) {
        let c = makeController(cwd: cwd, in: workspace, command: command, config: config, tab: index, page: page)
        workspace.setController(c, for: id)
        wire(c, id: id)
        c.start()
        if let config {
            c.applyRecipe(config.tabs[index], focus: config.focus.tab == index ? config.focus.region : .main)
        }
        layOutUnmounted(c)
        renderTabBar()
    }

    // An unmounted tab gets no layout pass, so its programs would start on libghostty's default grid.
    func layOutUnmounted(_ c: TabController) {
        c.layOutUnmounted(in: mountedCanvas?.frame ?? canvasHost.bounds)
    }

    private func select(_ id: TabID, slideFrom: SlideEdge? = nil) {
        closeModal()
        let workspace = activeWorkspace
        guard workspace.tabIDs.contains(id), id != workspace.activeID else { return }
        Log.info("tab switched", category: .tabs)
        closeFloatForTabChange()
        forms.cancelConfirm(navigating: true)
        let oldIndex = workspace.activeID.flatMap { workspace.tabIDs.firstIndex(of: $0) } ?? 0
        workspace.select(id)
        attentionCoordinator.visit(id)
        let newIndex = workspace.tabIDs.firstIndex(of: id) ?? 0
        mount(.slide(from: slideFrom ?? (newIndex > oldIndex ? .fromRight : .fromLeft)))
        attentionCoordinator.renderAttention()
    }

    /// Brings a tab on screen wherever it lives: its workspace first, then the tab itself.
    func reveal(_ id: TabID) {
        guard let workspace = workspace(of: id) else { return }
        guard workspace === activeWorkspace else {
            workspace.select(id)
            activate(workspace.id)
            return
        }
        select(id)
    }

    /// Swaps the whole canvas. An inactive workspace is detached and retained, the same as an inactive tab.
    func activate(
        _ id: WorkspaceID, transition: MountTransition? = nil, then finished: @escaping () -> Void = {}
    ) {
        guard let workspace = workspace(id: id), workspace !== activeWorkspace
        else { return finished() }
        Log.info("workspace switched", category: .tabs)
        closeModal()
        closeFloatForTabChange()
        forms.cancelConfirm(navigating: true)
        let transition = transition ?? slide(to: id)
        activeWorkspace = workspace
        mount(transition, then: finished)
        if let tab = workspace.activeID { attentionCoordinator.visit(tab) }
        attentionCoordinator.renderAttention()
    }

    private func slide(to new: WorkspaceID) -> MountTransition {
        let line = order.navigableWorkspaces
        guard let from = line.firstIndex(of: activeWorkspace.id), let to = line.firstIndex(of: new),
            from != to
        else { return .instant }
        return .slide(from: to > from ? .fromBottom : .fromTop)
    }

    private func cycleTab(_ delta: Int) {
        let ids = activeTabIDs
        guard ids.count > 1, let active = activeWorkspace.activeID,
            let i = ids.firstIndex(of: active)
        else { return }
        select(ids[(i + delta + ids.count) % ids.count], slideFrom: delta > 0 ? .fromRight : .fromLeft)
    }

    private func activateFromSidebar(_ row: SidebarRowID) {
        sidebar.hideReveal()
        switch row {
        case .workspace(let id):
            guard id != activeWorkspace.id else {
                restoreFocusToActive()
                return
            }
            activate(id)
        case .ghost(_, machine: _?): return
        case .ghost(let path, machine: nil):
            guard let parent = ghostParent(at: path) else { return }
            ConfigLoader.loadWorkspaces { [weak self] entries in
                self?.openWorkspace(entries.first { $0.path.standardizedFileURL.path == path } ?? parent)
            }
        }
    }

    func ghostParent(at path: String) -> Workspace? {
        workspaces.lazy.filter(\.isOnThisMac).compactMap(\.origin?.parent).first {
            $0.path.standardizedFileURL.path == path
        }
    }

    var order: WorkspaceOrder {
        WorkspaceOrder(
            workspaces, machines: listMachines?() ?? [], newerLayout: newerLayoutMachines?() ?? [])
    }

    private func cycleWorkspace(_ delta: Int) {
        guard let next = order.stop(after: activeWorkspace.id, delta) else { return }
        activate(next)
    }

    private func moveActiveTab(_ delta: Int) {
        let workspace = activeWorkspace
        guard !offline.refuses(workspace, .move), let id = workspace.activeID, workspace.move(id, by: delta) else {
            return
        }
        Log.info("tab moved", category: .tabs)
        renderTabBar()
        onLayoutChanged?()
    }

    private func openRenameTab(_ id: TabID) {
        guard let controller = controller(id), !offline.refuses(workspace(of: id), .rename) else { return }
        forms.cancelConfirm()
        if modal?.kind == .renameTab {
            closeModal()
            return
        }
        if modal != nil { closeModal() }
        let overlay = RenameOverlay(
            title: "Rename Tab", current: controller.title, placeholder: controller.liveTitle,
            onSubmit: { [weak self] name in
                guard let self else { return }
                if !offline.refuses(workspace(of: id), .rename) { renameTab(id, to: name) }
                closeModal()
            },
            onCancel: { [weak self] in self?.closeModal() })
        presentModal(overlay, kind: .renameTab, answering: id)
    }

    func renameTab(_ id: TabID, to name: String) {
        guard let workspace = workspace(of: id), let controller = workspace.controller(id) else { return }
        controller.pinnedTitle = name.isEmpty ? nil : name
        workspace.setTitle(controller.title, for: id)
        renderTabBar()
        onLayoutChanged?()
    }

    private func openRenameWorkspace(_ id: WorkspaceID) {
        guard let workspace = workspaces.first(where: { $0.id == id }), !offline.refuses(workspace, .rename)
        else { return }
        forms.cancelConfirm()
        if modal != nil { closeModal() }
        let overlay = RenameOverlay(
            title: "Rename Workspace", current: workspace.name, placeholder: workspace.givenName,
            onSubmit: { [weak self, weak workspace] name in
                guard let self else { return }
                if !offline.refuses(workspace, .rename) { renameWorkspace(id, to: name) }
                closeModal()
            },
            onCancel: { [weak self] in self?.closeModal() })
        presentModal(overlay, kind: .renameWorkspace)
    }

    @discardableResult
    func renameWorkspace(_ id: WorkspaceID, to name: String) -> Bool {
        guard let workspace = workspaces.first(where: { $0.id == id }) else { return false }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        workspace.pinnedName = trimmed.isEmpty ? nil : trimmed
        Log.info("workspace renamed", category: .workspace)
        renderTabBar()
        onLayoutChanged?()
        forms.refreshOpenPicker()
        onOpenWorkspacesChanged?()
        return true
    }

    private func closeTab(_ id: TabID, dismissingModal: Bool = true, by closer: TerminalCloser) {
        guard let workspace = workspace(of: id) else { return }
        let isShowing = id == activeWorkspace.activeID
        dismissOverlays(closing: id, isShowing: isShowing, dismissingModal: dismissingModal)
        removeTab(id, from: workspace, remounting: isShowing, by: closer)
    }

    func removeTab(_ id: TabID, by closer: TerminalCloser) { closeTab(id, dismissingModal: false, by: closer) }

    // The showing tab takes what answers whatever tab is showing; any tab takes the card or confirm aimed at it.
    private func dismissOverlays(closing id: TabID, isShowing: Bool, dismissingModal: Bool) {
        if isShowing {
            if dismissingModal { closeModal() }
            closeFloatForTabChange()
            forms.cancelConfirm(navigating: true)
        }
        if modal?.tab == id { closeModal() }
        if forms.confirmScope == .tab(id) { forms.cancelConfirm() }
    }

    private func removeTab(
        _ id: TabID, from workspace: WorkspaceController, remounting: Bool, by closer: TerminalCloser
    ) {
        Log.info("tab closed", category: .tabs)
        let tabController = workspace.controller(id)
        if mountedCanvas === tabController?.view {
            tabController?.view.removeFromSuperview()
            mountedCanvas = nil
        }
        for surfaceID in tabController?.surfaceIDs ?? [] {
            attentionCoordinator.dropAgent(surfaceID)
        }
        tabController?.shutdown(by: closer)
        floats.shutdownScope(id, by: closer)
        attentionCoordinator.dropTab(id)
        guard workspace.close(id) else { return closeWorkspace(workspace, by: closer) }
        if remounting {
            if let active = activeWorkspace.activeID { attentionCoordinator.visit(active) }
            mount(.instant)
        }
        attentionCoordinator.renderAttention()
    }

    private func closeWorkspace(_ workspace: WorkspaceController, by closer: TerminalCloser) {
        Log.info("workspace closed", category: .workspace)
        guard let place = order.navigableWorkspaces.firstIndex(of: workspace.id) else { return }
        workspaces.removeAll { $0 === workspace }
        workspace.recipeReadEnded()
        worktreeRemovedToasts[workspace.id].map(toasts.dismiss)
        guard !workspaces.isEmpty else {
            floats.shutdown(by: closer)
            return window.close()
        }
        guard workspace === activeWorkspace else {
            attentionCoordinator.renderAttention()
            return
        }
        land(at: place)
    }

    private func land(at place: Int) {
        let remaining = order.navigableWorkspaces
        let landing = remaining.isEmpty ? workspaces.first?.id : remaining[min(place, remaining.count - 1)]
        guard let next = workspaces.first(where: { $0.id == landing }) else { return }
        activeWorkspace = next
        mount(.slide(from: place < remaining.count ? .fromBottom : .fromTop))
        if let tab = next.activeID { attentionCoordinator.visit(tab) }
        attentionCoordinator.renderAttention()
    }

    private func togglesRunningFloat(_ chord: KeyInterceptor.ReservedChord) -> Bool {
        guard case .toggleToolFloat(let id) = chord else { return false }
        return floats.surfaceID(id) != nil
            && (floats.activeID == id || attentionCoordinator.floatAttention(id) >= .completed)
    }

    private func toggleRunningFloat(_ id: String) -> Bool {
        guard togglesRunningFloat(.toggleToolFloat(id)), let surface = floats.surfaceID(id) else { return false }
        if floats.activeID == id { floats.close() } else { floats.reveal(surface) }
        return true
    }

    // A palette opened over another palette takes its place in one frame, because a fade between two cards in one shell reads as a flicker.
    func presentModal(_ overlay: ModalOverlay, kind: ModalKind, answering tab: TabID? = nil) {
        let replaced = overlay is PaletteOverlay ? modal?.overlay as? PaletteOverlay : nil
        if activeWorkspace.activeController == nil {
            if replaced != nil { closeModal() }
            return
        }
        if replaced == nil { captureFocusReturn() }
        endModes()
        floats.cancelPendingOpen()
        forms.cancelPendingModal()
        presentWindowModal(overlay)
        if (overlay as? ModalShell)?.dimsWindow == true { dimWindow(under: overlay) }
        modal = (overlay, kind, tab)
        if replaced == nil { sidebar.setHoverCovered(true) }
        window.hoverCover = overlay
        overlay.focusInitialResponder()
        if let replaced, let palette = overlay as? PaletteOverlay {
            palette.takePlace(of: replaced)
        } else {
            overlay.animateIn()
        }
        attentionCoordinator.renderDock()
    }

    func closeModal() {
        forms.cancelPendingModal()
        guard let overlay = modal?.overlay else { return }
        modal = nil
        window.hoverCover = nil
        sidebar.setHoverCovered(false)
        if let dim = modalDim {
            modalDim = nil
            dim.hide { dim.removeFromSuperview() }
        }
        overlay.animateOut { overlay.removeFromSuperview() }
        returnFocusAfterOverlay()
        attentionCoordinator.renderDock()
    }

    func workspace(id: WorkspaceID) -> WorkspaceController? { controlCoordinator.workspace(id: id) }

    var activeWorkspaceIsLocal: Bool { activeWorkspace.machineID == nil }

    var machineNames: [(id: String?, name: String)] { sidebar.machineNames }

    func paletteCommands() -> [PaletteCommand] {
        CommandCatalog.commands(
            tabCount: activeTabIDs.count, workspaceCount: workspaces.count,
            keepAwakeIsOn: keepAwake?.isOn ?? false, agentsWorking: (keepAwake?.activeCount ?? 0) > 0,
            machines: machineActions?() == nil ? nil : listMachines?())
    }

    // Closing restores sidebar focus, and ending modes gives the confirm Return and Esc.
    func prepareForConfirm() {
        closeModal()
        endModes()
        if sidebar.hasFocus { focusReturn = sidebar.focusedStop ?? focusReturn }
    }

    func mountConfirm(_ card: ConfirmCard) {
        presentWindowModal(card)
        sidebar.setHoverCovered(true)
        window.hoverCover = card
        card.focusInitialResponder()
        card.animateIn()
        attentionCoordinator.renderDock()
    }

    func unmountConfirm(_ card: ConfirmCard) {
        window.hoverCover = nil
        sidebar.setHoverCovered(false)
        card.animateOut { card.removeFromSuperview() }
        returnFocusAfterOverlay()
        sidebar.edgeReveal.recheck()
        attentionCoordinator.renderDock()
    }

    func holdsWorkspace(at path: URL) -> Bool { controlCoordinator.configuredWorkspace(at: path) != nil }

    func configuredWorkspaceID(at path: URL) -> WorkspaceID? { controlCoordinator.configuredWorkspace(at: path)?.id }

    func activateWorkspace(at path: URL) {
        guard let workspace = controlCoordinator.configuredWorkspace(at: path) else { return }
        activate(workspace.id)
    }

    // In the sidebar's order, so the picker's Open section reads the way the rows beside it do.
    func runningWorkspaces() -> [RunningWorkspace] {
        RunningWorkspace.listed(in: order, of: workspaces, window: windowID)
    }

    func listing() -> ViewResult.Window { controlCoordinator.listing() }

    func listing(of pane: PaneHandle, in tab: TabID) -> ListResult.Pane {
        controlCoordinator.listing(of: pane, in: tab)
    }

    func listing(of id: WorkspaceID) -> ViewResult.Workspace? { controlCoordinator.listing(of: id) }

    func pane(token: Int) -> (tab: TabID, pane: PaneHandle)? { controlCoordinator.pane(token: token) }

    func pane(where matches: (PaneHandle) -> Bool) -> (tab: TabID, pane: PaneHandle)? {
        controlCoordinator.pane(where: matches)
    }

    func panes(childOf parent: Int) -> [(tab: TabID, pane: PaneHandle)] { controlCoordinator.panes(childOf: parent) }

    func panes(named name: String) -> [(tab: TabID, pane: PaneHandle)] { controlCoordinator.panes(named: name) }

    func updateRecord(pane token: Int, _ change: (inout PaneRecord) -> Void) {
        controlCoordinator.updateRecord(pane: token, change)
    }

    func holdsWorkspace(_ id: WorkspaceID) -> Bool { workspace(id: id) != nil }

    func activateWorkspace(_ id: WorkspaceID) { activate(id) }

    var activeWorkspaceID: WorkspaceID { activeWorkspace.id }

    func activeTab(of id: WorkspaceID) -> TabID? { workspace(id: id)?.activeID }

    func workspaceID(of tab: TabID) -> WorkspaceID? { workspace(of: tab)?.id }

    func workspaceName(of tab: TabID) -> String? { workspace(of: tab)?.name }

    func firstPaneToken(of tab: TabID) -> Int? { controller(tab)?.paneHandles.first?.token }

    func runsAgent(_ pane: PaneHandle) -> Bool { runsAgent(pane.surfaceID) }

    func runsAgent(_ surface: SurfaceID) -> Bool { attentionCoordinator.runsAgent(surface) }

    var workingAgents: Set<SurfaceID> { attentionCoordinator.workingAgents }

    func hasAgent(atOrAbove token: Int) -> Bool { controlCoordinator.hasAgent(atOrAbove: token) }

    func openFloatPane(in tab: TabID, running program: PaneProgram?, cwd: URL?) -> Int? {
        controller(tab)?.openFloatPane(running: program, cwd: cwd, in: floatArea.frame.size)
    }

    func openTab(in id: WorkspaceID, cwd: URL?, command: PaneProgram?) -> TabID? {
        guard let workspace = workspaces.first(where: { $0.id == id }) else { return nil }
        return openTab(in: workspace, cwd: cwd, command: command)
    }

    func openPageTab(in id: WorkspaceID, address: String, cwd: URL?, record: PaneRecord) -> (tab: TabID, pane: Int)? {
        guard let workspace = workspaces.first(where: { $0.id == id }) else { return nil }
        let tab = openTab(in: workspace, cwd: cwd, command: nil, page: PageLaunch(address: address, record: record))
        return controller(tab)?.pageHandles.first.map { (tab, $0.token) }
    }

    func page(token: Int) -> (tab: TabID, page: PageHandle)? { controlCoordinator.page(token: token) }

    func pages() -> [(tab: TabID, page: PageHandle)] { controlCoordinator.pages() }

    func openPage(
        _ address: String, beside token: Int, in tab: TabID, toward side: Direction, cwd: URL?, record: PaneRecord
    ) -> Int? {
        controller(tab)?.openPage(address, beside: token, toward: side, cwd: cwd, record: record)
    }

    // An empty address opens a blank page with its address field taking the keyboard.
    func openWebPane(_ address: String, at placement: WebPanePlacement) {
        if let side = placement.side {
            if floats.isOpen { return toastFloatBlocked() }
            activeController?.openWebPane(address, toward: side)
            return
        }
        guard let opened = openPageTab(in: activeWorkspace.id, address: address, cwd: sessionCWD, record: PaneRecord())
        else { return }
        focusPage(opened.pane, in: opened.tab)
        if address.isEmpty { controller(opened.tab)?.editAddress(ofPage: opened.pane) }
    }

    func focusPage(_ token: Int, in tab: TabID) {
        reveal(tab)
        if floats.isOpen { closeFloatForTabChange() }
        controller(tab)?.focusPane(token: token)
    }

    func listing(of page: PageHandle) -> ListResult.Pane { controlCoordinator.listing(of: page) }

    func openConfiguredWorkspace(_ ws: Workspace, origin: WorktreeOrigin? = nil) -> WorkspaceID {
        appendWorkspace(named: ws.title, at: ws.path, config: ws, origin: origin).id
    }

    func openUnconfiguredWorkspace(at folder: URL, named name: String? = nil) -> WorkspaceID {
        appendWorkspace(named: name, at: folder, config: nil).id
    }

    func closeStakes(tab id: TabID, sparingWorkOf spared: Int? = nil) -> CloseStakes? {
        controlCoordinator.closeStakes(tab: id, sparingWorkOf: spared)
    }

    func closeStakes(workspace id: WorkspaceID) -> CloseStakes? { controlCoordinator.closeStakes(workspace: id) }

    func focusedPane(of tab: TabID) -> PaneHandle? { controlCoordinator.focusedPane(of: tab) }

    func splitPane(_ token: Int, in tab: TabID, axis: SplitAxis, command: PaneProgram?, cwd: URL?)
        -> PaneSplitResult?
    {
        controller(tab)?.split(pane: token, axis: axis, command: command, cwd: cwd)
    }

    func splitRefusal(_ token: Int, in tab: TabID, axis: SplitAxis) -> PaneSplitResult? {
        controller(tab)?.splitRefusal(pane: token, axis: axis)
    }

    func closeStakes(closingTabOf tab: TabID) -> CloseStakes? { controlCoordinator.closeStakes(closingTabOf: tab) }

    func closeStakes(pane: PaneHandle, in tab: TabID, closedByItsParent: Bool = false) -> CloseStakes? {
        controlCoordinator.closeStakes(pane: pane, in: tab, closedByItsParent: closedByItsParent)
    }

    func closeFloatsOutlivingTheirAgents() { controlCoordinator.closeFloatsOutlivingTheirAgents() }

    func removePane(_ token: Int, in tab: TabID, by closer: TerminalCloser) {
        controlCoordinator.removePane(token, in: tab, by: closer)
    }

    func closeStakes(atPath path: URL) -> CloseStakes { controlCoordinator.closeStakes(atPath: path) }

    func workspaceOpenState(at path: URL) -> WorkspaceOpenState {
        if holdsWorkspace(at: path) { return .here }
        return isWorkspaceOpenInAnotherWindow?(path) == true ? .elsewhere : .closed
    }

    func openWorkspace(_ ws: Workspace, origin: WorktreeOrigin? = nil) {
        closeModal()
        if let open = controlCoordinator.configuredWorkspace(at: ws.path) {
            activate(open.id)
            return
        }
        if revealWorkspaceInAnotherWindow?(ws.path) == true { return }
        activate(appendWorkspace(named: ws.title, at: ws.path, config: ws, origin: origin).id, transition: .instant)
    }

    // The home folder, not the focused pane's: a workspace is a place, and folder identity makes two on one folder collide.
    func newWorkspace(named name: String? = nil) {
        closeModal()
        activate(appendWorkspace(named: name, at: ShellLaunch.defaultCWD, config: nil).id, transition: .instant)
    }

    // A machine's home folder is asked of it when its server reports none, so the workspace opens once it answers.
    func openWorkspace(on id: String, config: Workspace?) {
        closeModal()
        MachineWorkspaces.folder(of: config, on: id, among: listMachines?() ?? []) { [weak self] folder in
            guard let self else { return }
            if let refusal = MachineWorkspaces.refusal(
                on: id, among: listMachines?() ?? [], newerLayout: newerLayoutMachines?() ?? [])
            {
                return showToast(refusal)
            }
            activate(appendWorkspace(named: config?.title, at: folder, config: config, on: id).id, transition: .instant)
        }
    }

    private func appendWorkspace(
        named name: String?, at folder: URL, config: Workspace?, origin: WorktreeOrigin? = nil,
        on machineID: String? = nil
    ) -> WorkspaceController {
        Log.info("workspace opened", category: .workspace)
        let tabs = (0..<(config?.tabs.count ?? 1)).map { _ in mintTabID() }
        let workspace = WorkspaceController(
            id: mintWorkspaceID(), isConfigured: config != nil, name: name, folder: folder, firstTab: tabs[0],
            origin: origin, machineID: machineID, machineConfig: machineID.flatMap { _ in config },
            seat: groupSeat(config: config, origin: origin, folder: folder, on: machineID))
        appendWorkspace(workspace)
        for (index, tab) in tabs.enumerated() {
            if index > 0 { workspace.append(tab) }
            installController(id: tab, in: workspace, cwd: folder, config: config, tab: index)
        }
        if let config { workspace.select(tabs[config.focus.tab]) }
        renderTabBar()
        return workspace
    }

    func groupSeat(config: Workspace?, origin: WorktreeOrigin?, folder: URL, on machineID: String?) -> Int? {
        let group = config.map { _ in (origin?.parent.path ?? folder).standardizedFileURL.path }
        return group.flatMap { WorkspaceOrder.seat(joining: $0, on: machineID, among: workspaces) }
    }

    func appendWorkspace(_ workspace: WorkspaceController) {
        workspaces.append(workspace)
    }

    func replaceInitialWorkspaces(_ blank: [WorkspaceController], active: WorkspaceController) {
        workspaces.removeAll { workspace in blank.contains { $0 === workspace } }
        for workspace in blank { workspace.shutdown(by: .agent) }
        activeWorkspace = active
        machinesChanged()
    }

    func restore(_ restored: [LayoutRestore.RestoredWorkspace], active: Int) {
        controlCoordinator.restore(restored, active: active)
    }

    func awaitsReattach(to address: String) -> Bool { controlCoordinator.awaitsReattach(to: address) }

    var holdsRecoveredWorkspace: Bool { controlCoordinator.holdsRecoveredWorkspace }

    var configuredFolders: [(UUID, URL)] { controlCoordinator.configuredFolders }

    func adoptScratch(_ address: String, forTab key: UUID) -> Bool {
        controlCoordinator.adoptScratch(address, forTab: key)
    }

    func adopt(_ orphan: LayoutRestore.Orphan, into placement: OrphanPlacement) -> Bool {
        controlCoordinator.adopt(orphan, into: placement)
    }

    func apply(
        _ layouts: [LayoutDocument.Workspace], on machine: String?, opening: [LayoutRestore.RestoredWorkspace] = [],
        gaining: [UUID: LayoutRestore.RestoredWorkspace] = [:], address: (TerminalSurface) -> String?,
        detach: ([TerminalSurface]) -> Void
    ) {
        controlCoordinator.apply(
            layouts, on: machine, opening: opening, gaining: gaining, address: address, detach: detach)
    }

    func layoutView(address: (TerminalSurface) -> String?) -> LayoutViewMemory.Window {
        controlCoordinator.layoutView(address: address)
    }

    func handle(_ chord: KeyInterceptor.ReservedChord) {
        markUsed()
        if activeWorkspace.activeID == nil { return }
        forms.closingModalKind = nil
        let active = activeController
        if isConfirmOpen { return }
        if let modal {
            if modal.overlay.isShowingOverlaidCard { return }
            if let selfToggle = modal.kind.selfToggle, chord == selfToggle {
                closeModal()
                return
            }
            if modal.overlay.handle(chord) { return }
            if modal.kind == .repoPicker, chord == .createWorktree {
                forms.createWorktreeFromPicker()
                return
            }
            if modal.kind == .repoPicker, chord == .removeWorktree {
                forms.removeSelectedWorktreeInPicker()
                return
            }
            if modal.kind == .repoPicker, chord == .newWorkspace {
                newWorkspace(named: (modal.overlay as? RepoPickerOverlay)?.newWorkspaceName)
                return
            }
            switch chord {
            case .toggleSidebar:
                toggleSidebar()
                return
            case .toggleRepoPicker, .toggleCommandPalette, .toggleAgentPicker, .openSettings, .toggleToolFloat,
                .reportIssue, .newTool:
                guard !modal.kind.isForm else { return }
                forms.closingModalKind = modal.kind
                if !(modal.overlay is PaletteOverlay && chord.opensPalette) { closeModal() }
            default:
                return
            }
        }
        if floats.isOpen {
            switch chord {
            case .closePane:
                floats.close()
                return
            case .navLeft, .navRight, .navUp, .navDown, .prevPane, .nextPane, .focusSidebar,
                .splitVertical, .splitHorizontal,
                .resizeLeft, .resizeRight, .resizeUp, .resizeDown,
                .toggleBottomDrawer, .toggleRightDrawer, .toggleZoom:
                toastFloatBlocked()
                return
            case .toggleCommandPalette, .toggleRepoPicker, .toggleAgentPicker, .openSettings, .reportIssue, .newTool,
                .renameTab, .renameWorkspace:
                floats.close()
            case .toggleToolFloat, .newTab, .newWindow, .closeTab, .closeWindow,
                .selectTab, .prevTab, .nextTab,
                .moveTabLeft, .moveTabRight, .fillScreen, .toggleSidebar, .peekSidebar,
                .increaseFontSize, .decreaseFontSize, .resetFontSize, .selectAll,
                .toggleScrollMode, .toggleSearch, .searchSelection, .findNext, .findPrevious,
                .scrollToTop, .scrollToBottom, .scrollPageUp, .scrollPageDown, .scrollToSelection,
                .jumpToPreviousPrompt, .jumpToNextPrompt, .pasteSelection, .clearScreen,
                .writeScreenFile, .copyScreenFilePath, .openScreenFile,
                .dismissToast, .dismissAllToasts,
                .selectWorkspace, .prevWorkspace, .nextWorkspace, .closeWorkspace, .newWorkspace,
                .nextWaitingAgent, .newWebPane:
                break
            default:
                return
            }
        }
        switch chord {
        case .newWebPane(let placement): openWebPane("", at: placement)
        case .splitVertical:
            Log.info("pane split (vertical)", category: .panes)
            if !offline.refuses(activeWorkspace, .split) { active?.split(.vertical) }
        case .splitHorizontal:
            Log.info("pane split (horizontal)", category: .panes)
            if !offline.refuses(activeWorkspace, .split) { active?.split(.horizontal) }
        case .prevPane: active?.cyclePane(-1)
        case .nextPane: active?.cyclePane(1)
        case .navLeft: navigate(.left)
        case .navRight: navigate(.right)
        case .navUp: navigate(.up)
        case .navDown: navigate(.down)
        case .resizeLeft: active?.resize(.left)
        case .resizeRight: active?.resize(.right)
        case .resizeUp: active?.resize(.up)
        case .resizeDown: active?.resize(.down)
        case .newTab: newTab()
        case .selectTab(let n):
            let idx = n - 1
            let ids = activeTabIDs
            if idx >= 0 && idx < ids.count { select(ids[idx]) }
        case .prevTab: cycleTab(-1)
        case .nextTab: cycleTab(1)
        case .moveTabLeft: moveActiveTab(-1)
        case .moveTabRight: moveActiveTab(1)
        case .renameTab: activeWorkspace.activeID.map { openRenameTab($0) }
        case .renameWorkspace: openRenameWorkspace(activeWorkspace.id)
        case .closePane:
            Log.info("close pane", category: .panes)
            requestClosePane()
        case .closeTab:
            Log.info("close tab", category: .tabs)
            activeWorkspace.activeID.map(requestCloseTab)
        case .closeWindow:
            Log.info("close window", category: .tabs)
            requestCloseWindow()
        case .newWindow, .reloadConfig, .checkForUpdates,
            .increaseFontSize, .decreaseFontSize, .resetFontSize,
            .keepAwake, .turnOffKeepAwake, .keepAwakeUntilAgentsFinish, .keepAwakeForOneHour, .keepAwakeWithDisplay:
            onAppGlobalCommand?(chord)
        case .toggleBottomDrawer:
            if active?.drawerStartsTerminal(.bottom) == true, offline.refuses(activeWorkspace, .openDrawer) { break }
            Log.info("bottom drawer toggled", category: .drawers)
            active?.toggleBottomDrawer()
        case .toggleRightDrawer:
            if active?.drawerStartsTerminal(.right) == true, offline.refuses(activeWorkspace, .openDrawer) { break }
            Log.info("right drawer toggled", category: .drawers)
            active?.toggleRightDrawer()
        case .toggleZoom:
            Log.info("zoom toggled", category: .panes)
            search.end()
            active?.toggleZoom()
            updateModeHandler()
        case .dismissToast: builtToasts?.dismissOldest()
        case .dismissAllToasts: builtToasts?.dismissAll()
        case .toggleScrollMode: toggleScrollMode()
        case .toggleSearch: toggleSearch()
        case .searchSelection: searchSelection()
        case .findNext: search.step(.next)
        case .findPrevious: search.step(.previous)
        case .scrollToTop: scrollFocusedPane(.top)
        case .scrollToBottom: scrollFocusedPane(.bottom)
        case .scrollPageUp: scrollFocusedPane(.pageFraction(-1))
        case .scrollPageDown: scrollFocusedPane(.pageFraction(1))
        case .scrollToSelection: scrollFocusedPane(.selection)
        case .jumpToPreviousPrompt: scrollFocusedPane(.prompt(-1))
        case .jumpToNextPrompt: scrollFocusedPane(.prompt(1))
        case .clearScreen: modeTarget?.surface.clearScreen()
        case .selectAll: selectAll(nil)
        case .writeScreenFile: modeTarget?.surface.writeScreenToFile(.paste)
        case .copyScreenFilePath: modeTarget?.surface.writeScreenToFile(.copy)
        case .openScreenFile: modeTarget?.surface.writeScreenToFile(.open)
        case .pasteSelection: pasteSelection()
        case .fillScreen: toggleFillScreen()
        case .toggleSidebar: toggleSidebar()
        case .focusSidebar:
            if !sidebar.isShown { toggleSidebar() }
            if sidebar.isRevealed {
                endModes()
                sidebar.focusRevealedCard()
            } else {
                _ = focusSidebar()
            }
        case .peekSidebar:
            if canPeekSidebar { sidebar.togglePeek() }
        case .toggleToolFloat(let id):
            forms.cancelPendingModal()
            if let spec = ToolFloatCatalog.byID(id) { floats.toggle(spec) }
        case .toggleRepoPicker: forms.toggleRepoPicker()
        case .createWorktree:
            if let row = sidebar.focusedWorktreeParent {
                forms.createWorktreeFromSidebar(row)
            } else if let refusal = sidebar.focusedWorktreeRefusal {
                toastNoNewWorktree(refusal)
            }
        case .removeWorktree: break
        case .toggleCommandPalette: forms.toggleCommandPalette()
        case .openSettings: forms.openSettings()
        case .reportIssue: forms.openReportIssue()
        case .newTool: forms.openNewToolForm()
        case .selectWorkspace(let n):
            let stops = order.navigableWorkspaces
            if stops.indices.contains(n - 1) { activate(stops[n - 1]) }
        case .prevWorkspace: cycleWorkspace(-1)
        case .nextWorkspace: cycleWorkspace(1)
        case .nextWaitingAgent: attentionCoordinator.jumpToNextWaitingAgent()
        case .toggleAgentPicker: forms.toggleAgentPicker()
        case .closeWorkspace:
            Log.info("close workspace", category: .workspace)
            requestCloseWorkspace(activeWorkspace)
        case .newWorkspace: newWorkspace()
        }
    }

    private func navigate(_ direction: Direction) {
        guard sidebar.hasFocus else {
            guard let activeController else { return navigateFromConnect(direction) }
            return activeController.navigate(direction)
        }
        if direction == .right { restoreFocusToActive() } else { activeController?.toastNoNeighbor(direction) }
    }

    private var connectNoNeighborToasts = ToastThrottle<Direction>()

    // Connect is one panel with nothing beside it, so only its left edge leads anywhere: to the sidebar.
    private func navigateFromConnect(_ direction: Direction) {
        guard direction == .left, !focusSidebar(),
            let hint = Self.sidebarHint(for: direction, sidebarDocked: sidebar.isDocked),
            connectNoNeighborToasts.allows(direction)
        else { return }
        toasts.show(TabController.noNeighborToast(direction, hint: hint))
    }

    private func focusSidebar() -> Bool {
        guard sidebar.isDocked else { return false }
        endModes()
        sidebar.focusActiveRow()
        return true
    }

    private func toggleSidebar() {
        Log.info("sidebar toggled", category: .workspace)
        defer { onLayoutChanged?() }
        if sidebar.hasFocus { restoreFocusToActive() }
        keepAwakeMenu?.close()
        guard sidebar.isDocked || sidebar.canDock(in: window, atFrameWidth: window.frame.width) else {
            sidebar.toggleFloat()
            return
        }
        let onScreen = (activeController?.allSurfaces ?? []) + [floats.shownSurface].compactMap { $0 }
        sidebar.toggle(holding: onScreen, in: container)
    }

    func yieldSidebarIfNarrow(forPanes: Bool = false) { sidebar.yield(to: window, forPanes: forPanes, in: container) }

    private var preFillFrame: NSRect?
    var layoutFrame: NSRect { preFillFrame ?? window.frame }

    // A filled window's frame is the screen's, and only `preFillFrame` can undo it, which a relaunch loses.
    private func rememberFrame() {
        onLayoutChanged?()
        frameMemory?.remember(window, placedFrame: preFillFrame ?? window.frame)
    }

    private func toggleFillScreen() {
        let animate = !Motion.isReduceMotionEnabled()
        if let restore = preFillFrame {
            preFillFrame = nil
            window.setFrameWithinLimits(restore, animate: animate)
            return
        }
        guard let visible = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        preFillFrame = window.frame
        window.setFrame(visible, display: true, animate: animate)
    }

    var tabCount: Int { allTabIDs.count }

    private var wasPressedOrCommanded = false

    func markUsed() { wasPressedOrCommanded = true }

    var isUntouched: Bool {
        guard !wasPressedOrCommanded, workspaces.count == 1, modal == nil, !isConfirmOpen,
            window.attachedSheet == nil, !allTerminalSurfaces.contains(where: \.hasTakenInput)
        else { return false }
        let tabs = layout(address: { _ in nil }).flatMap(\.tabs)
        return tabs.count == 1 && tabs[0].terminals.count == 1
    }

    // A served surface's program outlives the quit, so only a surface the server does not serve makes quit ask.
    func quitWouldStopWork(outside server: TerminalServer?) -> Bool {
        guard let server else { return windowIsRunning }
        return allTerminalSurfaces.contains { !server.serves($0) }
    }

    func selectTab(_ id: TabID) { reveal(id) }

    func clearActiveTabNotification() {
        guard let id = activeWorkspace.activeID else { return }
        AgentNotifier.shared.clear(.tab(windowID: windowID, tabID: id))
    }

    private func requestClosePane() {
        guard let active = activeController, let tab = activeWorkspace.activeID else { return }
        if active.closePageFloat() { return }
        if active.isDrawerFocused {
            guard !offline.refuses(activeWorkspace, .close) else { return }
            guard active.focusedDrawerIsBusy else { return active.closeFocusedDrawer() }
            let close = offline.rechecking(activeWorkspace, .close) { [weak self] in
                self?.activeController?.closeFocusedDrawer()
            }
            forms.presentConfirm(CloseWarning.prompt(closing: .drawer, naming: []), onConfirm: close)
            return
        }
        let pane = focusedPane(of: tab)
        confirmClosing(pane, in: tab, lastPane: active.isSinglePane, refusing: .closing(pane)) { [weak self] in
            guard let self, let active = self.activeController else { return }
            if active.closeFocused() == false { self.activeWorkspace.activeID.map { self.closeTab($0, by: .user) } }
        }
    }

    private func requestClose(agent surface: SurfaceID, refusing action: OfflineMachineGate.Action = .closeAgent) {
        guard let found = pane(where: { $0.surfaceID == surface }), found.pane.drawer == nil,
            let c = controller(found.tab)
        else { return }
        let lastPane = c.isSinglePane && found.pane.location == .tree
        confirmClosing(found.pane, in: found.tab, lastPane: lastPane, refusing: action) { [weak self] in
            guard let self, let live = self.pane(where: { $0.surfaceID == surface }), live.tab == found.tab
            else { return }
            self.removePane(live.pane.token, in: live.tab, by: .user)
        }
    }

    private func confirmClosing(
        _ pane: PaneHandle?, in tab: TabID, lastPane: Bool, refusing action: OfflineMachineGate.Action,
        close unchecked: @escaping () -> Void
    ) {
        guard let workspace = workspace(of: tab), !offline.refuses(workspace, action) else { return }
        let close = offline.rechecking(workspace, action, unchecked)
        let children =
            lastPane
            ? controlCoordinator.childStakes(closing: [tab])
            : controlCoordinator.childStakes(closing: [], panes: Set([pane?.token].compactMap { $0 }))
        let closesWindow =
            lastPane && workspace.tabIDs.count == 1 && holdsOneWorkspace || children.closesWindow
        let needsConfirm =
            closesWindow
            || !children.otherWindows.isEmpty
            || pane?.surface.isBusy == true
            || children.isRunning
            || (lastPane && controlCoordinator.isRunning(tab: tab))
        guard needsConfirm else { return close() }

        let subject: CloseWarning.Subject =
            closesWindow ? .lastPane(running: windowIsRunning) : (lastPane ? .tab : .pane)
        let names =
            closesWindow
            ? runningNamesInWindow() + children.names(outside: self)
            : (lastPane ? controlCoordinator.hiddenRunningNames(inTab: tab) : []) + children.names
        forms.presentConfirm(
            CloseWarning.prompt(closing: subject, naming: names, closingOtherWindows: children.otherWindows.count),
            scope: .tab(tab), onConfirm: close)
    }

    private func requestCloseTab(_ id: TabID) {
        guard let workspace = workspace(of: id), !offline.refuses(workspace, .close) else { return }
        let children = controlCoordinator.childStakes(closing: [id])
        let closesWindow = workspace.tabIDs.count == 1 && holdsOneWorkspace || children.closesWindow
        guard
            closesWindow || controlCoordinator.isRunning(tab: id) || children.isRunning
                || !children.otherWindows.isEmpty
        else {
            closeTab(id, by: .user)
            return
        }
        let subject: CloseWarning.Subject =
            closesWindow ? .lastTab(running: windowIsRunning) : .tab
        let names =
            closesWindow
            ? runningNamesInWindow() + children.names(outside: self)
            : controlCoordinator.hiddenRunningNames(inTab: id) + children.names
        forms.presentConfirm(
            CloseWarning.prompt(closing: subject, naming: names, closingOtherWindows: children.otherWindows.count),
            scope: .tab(id),
            onConfirm: offline.rechecking(workspace, .close) { [weak self] in self?.closeTab(id, by: .user) })
    }

    func requestCloseWorkspace(id: WorkspaceID) {
        guard let workspace = workspaces.first(where: { $0.id == id }) else { return }
        requestCloseWorkspace(workspace)
    }

    private func requestCloseWorkspace(_ workspace: WorkspaceController) {
        guard !offline.refuses(workspace, .close) else { return }
        let children = controlCoordinator.childStakes(closing: Set(workspace.tabIDs))
        let closesWindow = holdsOneWorkspace || children.closesWindow
        guard
            closesWindow || controlCoordinator.isRunning(workspace: workspace) || children.isRunning
                || !children.otherWindows.isEmpty
        else {
            closeTabs(of: workspace) { closeTab($0, by: .user) }
            return
        }
        let subject: CloseWarning.Subject =
            closesWindow ? .lastWorkspace(running: windowIsRunning) : .workspace(workspace.name)
        let names =
            closesWindow
            ? runningNamesInWindow() + children.names(outside: self)
            : controlCoordinator.runningTabNames(in: workspace) + children.names
        let close = offline.rechecking(workspace, .close) { [weak self] in
            self?.closeTabs(of: workspace) { self?.closeTab($0, by: .user) }
        }
        forms.presentConfirm(
            CloseWarning.prompt(closing: subject, naming: names, closingOtherWindows: children.otherWindows.count),
            onConfirm: close)
    }

    var holdsOneWorkspace: Bool { workspaces.count == 1 }

    func removeWorkspace(_ id: WorkspaceID, by closer: TerminalCloser) {
        guard let workspace = workspaces.first(where: { $0.id == id }) else { return }
        closeTabs(of: workspace) { removeTab($0, by: closer) }
    }

    private func closeTabs(of workspace: WorkspaceController, closing close: (TabID) -> Void) {
        let background = workspace.tabIDs.filter { $0 != workspace.activeID }
        for id in background + [workspace.activeID].compactMap({ $0 }) { close(id) }
    }

    private func requestCloseWindow() {
        guard let prompt = controlCoordinator.closeWindowPrompt() else { return window.close() }
        forms.presentConfirm(prompt, scope: .window) { [weak self] in self?.window.close() }
    }

    var windowIsRunning: Bool { controlCoordinator.windowIsRunning }

    func runningNamesInWindow() -> [String] { controlCoordinator.runningNamesInWindow() }

    @objc func copy(_ sender: Any?) {
        guard !isConfirmOpen, !isModalOverlayOpen, let text = editSurface?.copySelection(), !text.isEmpty else {
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    @objc func paste(_ sender: Any?) {
        guard !isConfirmOpen, !isModalOverlayOpen, let surface = editSurface else { return }
        clipboardPaste?.paste(into: surface) { [weak self] in self?.showToast($0) }
    }
    @objc func selectAll(_ sender: Any?) {
        if isConfirmOpen || isModalOverlayOpen { return }
        editSurface?.selectAll()
    }
    private var editSurface: TerminalSurface? {
        floats.isOpen ? floats.shownSurface : activeController?.focusedScrollTarget?.surface
    }

    func wire(_ c: TabController, id: TabID) {
        c.onTitleChanged = { [weak self] in
            guard let self, let workspace = self.workspace(of: id), let c = workspace.controller(id)
            else { return }
            workspace.setTitle(c.title, for: id)
            self.refreshWorkspaceNames()
            self.attentionCoordinator.renderAttention()
        }
        c.onLastPaneClosed = { [weak self] in self?.closeTab(id, by: $0) }
        c.onPaneTokensReleased = { [weak self] tokens in
            self?.workspace(of: id)?.recipeReadEnded(panes: Set(tokens))
            guard let self else { return }
            self.controlCoordinator.paneTokensReleased(tokens)
        }
        c.running = { [weak self] id, surface in
            self?.attentionCoordinator.program(id, surface) ?? PaneIdentity.running(in: surface)
        }
        c.onHeaderControl = { [weak self, weak c] chord in
            guard let self, c === self.activeController else { return }
            self.handle(chord)
        }
        c.floatPanePresenter = floats
        c.removedWorktree = { [weak self] in self?.workspace(of: id)?.removedWorktree }
        c.onOverlayStateChanged = { [weak self] in self?.attentionCoordinator.renderDock() }
        c.onLayoutChanged = { [weak self] in self?.onLayoutChanged?() }
        c.onRequestToast = { [weak self] content in self?.toasts.show(content) }
        c.openPagesElsewhere = { [weak self, weak c] in
            OpenPages.outside(c, in: self?.controlCoordinator.familyWindows ?? [])
        }
        c.onFocusOpenPage = { [weak self] in OpenPages.focus($0, in: self?.controlCoordinator.familyWindows ?? []) }
        c.onConfirmPageDownload = { [weak self] prompt, answer in
            guard let self, !self.didTearDown, self.modal == nil, !self.isConfirmOpen else { return answer(false) }
            self.forms.presentConfirm(prompt, onConfirm: { answer(true) }, onCancel: { answer(false) })
        }
        c.onPaneStartFailed = { [weak self] retry, close in
            guard let self else { return }
            SurfaceFailureToast.show(in: toasts, retry: retry, close: close)
        }
        c.onFocusChanged = { [weak self, weak c] in
            guard let self, c === self.activeController else { return }
            self.forms.cancelConfirm(navigating: true)
            self.forms.confirmCard?.reclaimKeyboard()
            self.endModes()
            self.attentionCoordinator.answerFocusedAgent()
            self.syncWindowFocus()
        }
        c.focusPastLeftEdge = { [weak self, weak c] in
            guard let self, c === self.activeController else { return false }
            return self.focusSidebar()
        }
        c.noNeighborHint = { [weak self] direction in
            self.flatMap { Self.sidebarHint(for: direction, sidebarDocked: $0.sidebar.isDocked) }
        }
        c.onSurfaceEvent = { [weak self] surface, event in self?.report(surface, event) }
        c.onProgress = { [weak self] surface, progress in
            self?.attentionCoordinator.progressChanged(surface: surface, progress: progress)
        }
        c.onProgramStatus = { [weak self] surface, status in
            self?.attentionCoordinator.programStatusChanged(surface: surface, status: status)
        }
        c.onTitle = { [weak self] surface, title in
            self?.attentionCoordinator.titleChanged(surface: surface, title: title)
        }
        c.onSurfaceShown = { [weak self] surface in self?.attentionCoordinator.surfaceShown(surface) }
        c.onSurfacesRegistered = { [weak self] ids in
            for pane in ids { self?.attentionCoordinator.register(pane, tab: id) }
            self?.onLayoutChanged?()
        }
        c.onSurfacesReleased = { [weak self] ids in
            self?.onLayoutChanged?()
            for pane in ids { self?.floats.hidePane(pane) }
            self?.attentionCoordinator.release(ids)
        }
        c.onProgramLaunched = { [weak self] surface, command in
            self?.attentionCoordinator.programLaunched(surface, command)
        }
        c.onNotification = { [weak self] surface, n in
            self?.attentionCoordinator.agentNotified(surface: surface, id: id, notification: n)
        }
        c.onCommandFinished = { [weak self] surface, result in
            self?.attentionCoordinator.commandFinished(surface: surface, id: id, result: result)
        }
    }

    // Presence, not just focus: an agent that speaks while you are in another app has not been seen.
    static var isPresent: (NSWindow) -> Bool = { NSApp.isActive && $0.isKeyWindow }
    static var clock: MainClock = TimerClock()
    static let titlePollInterval: TimeInterval = 1.5
    // A branch switched on another machine shows within this; probing it every tick would hold most of its exec slots.
    static let remoteBranchProbeInterval: TimeInterval = 10

    func reveal(surfaceWhere matches: (TerminalSurface) -> Bool) -> Bool {
        if let place = pane(where: { matches($0.surface) }) {
            focus(place.pane.surfaceID, in: place.tab)
            return true
        }
        let float = floats.allSurfaces.first(where: matches).flatMap { floats.idBySurface[ObjectIdentifier($0)] }
        float.map(attentionCoordinator.jumpToAgent)
        return float != nil
    }

    var shownSurface: SurfaceID? { attentionCoordinator.shownSurface }

    func agentItems() -> [SidebarAgentItem] { attentionCoordinator.agentItems() }

    func jumpToAgent(_ surface: SurfaceID) { attentionCoordinator.jumpToAgent(surface) }

    func keyReachedFocus(_ event: NSEvent) { attentionCoordinator.keyReachedFocus() }

    func focus(_ surface: SurfaceID, in tab: TabID) {
        reveal(tab)
        if let c = controller(tab), c.isFloatPane(surface), let view = c.surface(surface) {
            forms.cancelConfirm(navigating: true)
            guard !isConfirmOpen else { return }
            return floats.showPane(view, id: surface, tab: tab)
        }
        if floats.isOpen { closeFloatForTabChange() }
        controller(tab)?.focus(surface: surface)
    }

    func openWorkspaceForTesting(_ ws: Workspace, origin: WorktreeOrigin? = nil) {
        openWorkspace(ws, origin: origin)
    }

    var focusedSurfaceForTesting: TerminalSurface? { activeController?.focusedScrollTarget?.surface }

    // Not the focused scroll target, which is nil whenever something other than a pane holds focus.
    var anyTerminalSurface: TerminalSurface? { activeController?.allSurfaces.first }

    var dockForTesting: ToggleDock { dock }

    func newTabForTesting() { handle(.newTab) }

    var floatsForTesting: ToolFloatController { floats }

    var tabOrderForTesting: [TabID] { activeTabIDs }

    var workspaceIDsForTesting: [WorkspaceID] { workspaces.map(\.id) }

    var workspaceNamesForTesting: [String] { workspaces.map(\.name) }

    func controllerForTesting(tab id: TabID) -> TabController? { controller(id) }

    func machinesChanged() {
        renderTabBar()
        attentionCoordinator.renderAgents()
        MachineRecipes.take(
            into: workspaces, among: listMachines?() ?? [], load: MachineRecipes.loading(through: terminalServer))
    }

    func renderTabBar() {
        window.title = activeWorkspace.name
        sidebar.render(
            order: order, workspaces: workspaces, active: activeWorkspace,
            machines: listMachines?() ?? [], newerLayout: newerLayoutMachines?() ?? [])
        attentionCoordinator.renderAgents()
        attentionCoordinator.refreshCards()
    }

    private func bindFirstControllerIfNeeded() {
        let workspace = activeWorkspace
        guard let firstID = workspace.activeID, let c = workspace.controller(firstID)
        else { return }
        wire(c, id: firstID)
    }

    // Ends capture and modes unconditionally: both handlers are app-wide and would strand every other window.
    private func tearDown(keepingPages: Bool = false) {
        guard !didTearDown else { return }
        didTearDown = true
        let keepsPages = onWillTearDown?() == true || keepingPages
        attentionCoordinator.windowWillClose()
        forms.cancelPendingModal()
        modal?.overlay.windowWillTearDown()
        forms.cancelConfirm()
        keybindCapturer?.endCapture()
        endModes()
        stopTitlePoll?()
        stopTitlePoll = nil
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        configObserver = nil
        floats.shutdown(by: .user)
        keepAwakeMenu?.shutdown()
        sidebar.shutdown()
        for workspace in workspaces { workspace.shutdown(by: .user, keepingPageImages: keepsPages) }
        onClosed?()
    }
}

extension WindowController: NSWindowDelegate {
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard controlCoordinator.closeWindowPrompt() != nil else { return true }
        requestCloseWindow()
        return false
    }

    func windowWillClose(_ notification: Notification) { tearDown() }

    func windowDidResize(_ notification: Notification) {
        yieldSidebarIfNarrow()
        if !window.inLiveResize { rememberFrame() }
    }

    func windowDidEndLiveResize(_ notification: Notification) { rememberFrame() }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        sidebar.yield(
            to: window, atFrameWidth: frameSize.width, forPanes: frameSize.width < window.frame.width, in: container)
        return window.sizeKeepingPaneFloors(frameSize)
    }

    func windowDidMove(_ notification: Notification) { rememberFrame() }

    func windowDidResignKey(_ notification: Notification) {
        windowIsKey = false
        syncWindowFocus()
        endModes()
        sidebar.edgeReveal.recheck()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        windowIsKey = true
        rememberFrame()
        syncWindowFocus()
        sidebar.edgeReveal.recheck()
        sidebar.refreshBranches()
        attentionCoordinator.windowDidBecomeKey()
    }

    // Quit never fires `windowWillClose`, so without this every shell is orphaned.
    func tearDownForQuit() { tearDown(keepingPages: true) }

    func endToolFloats() { floats.endToolFloats() }
}
