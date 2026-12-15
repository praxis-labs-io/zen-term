import AppKit
import ControlProtocol
import LayoutKit
import PageKit
import PaneKit
import TerminalKit
import WorktreeKit

enum DrawerEdge {
    case bottom, right

    var symbol: String {
        switch self {
        case .bottom: return "rectangle.bottomthird.inset.filled"
        case .right: return "rectangle.trailingthird.inset.filled"
        }
    }

    var toggleChord: KeyInterceptor.ReservedChord {
        switch self {
        case .bottom: return .toggleBottomDrawer
        case .right: return .toggleRightDrawer
        }
    }
}

enum ZoomedPanel: Equatable { case pane, bottomDrawer, rightDrawer }

struct OverlayState: Equatable {
    var isBottomOpen = false
    var isRightOpen = false
    var zoomed: ZoomedPanel?
    var bottomBusy = false
    var rightBusy = false
}

final class TabController: NSObject {
    let view = NSView()
    // Layer-backed so floats added into it later render their drop shadows.
    private let content = NSView()
    private let paneCanvas: PaneCanvasController
    private let paneFloats: PaneFloats
    private lazy var pageFloats = makePageFloats()
    private let canvas: NSView

    private static var bottomDrawerFraction: CGFloat { GeneralConfig.current.bottomDrawerFraction }
    private static var rightDrawerFraction: CGFloat { GeneralConfig.current.rightDrawerFraction }
    private var bottomDrawerRatio = min(
        TabController.bottomDrawerFraction, TabController.maxDrawerFraction)
    private var rightDrawerRatio = min(
        TabController.rightDrawerFraction, TabController.maxDrawerFraction)
    private static var drawerResizeStep: CGFloat { GeneralConfig.current.drawerResizeStep }
    private static let minDrawerExtent: CGFloat = 160
    private static var maxDrawerFraction: CGFloat { GeneralConfig.current.maxDrawerFraction }

    private var bottomDrawerSurface: TerminalSurface?
    private var bottomDrawerPanel: PanelHostView?
    private var isBottomOpen = false {
        didSet {
            onOverlayStateChanged?()
            onLayoutChanged?()
            if isBottomOpen, let id = bottomDrawerSurfaceID { onSurfaceShown?(id) }
        }
    }
    private var bottomDrawerToken: Int?
    private var bottomDrawerSurfaceID: SurfaceID?

    private var rightDrawerSurface: TerminalSurface?
    private var rightDrawerPanel: PanelHostView?

    private var isRightOpen = false {
        didSet {
            onOverlayStateChanged?()
            onLayoutChanged?()
            if isRightOpen, let id = rightDrawerSurfaceID { onSurfaceShown?(id) }
        }
    }
    private var rightDrawerToken: Int?
    private var rightDrawerSurfaceID: SurfaceID?

    private let isToolFloatOpen: () -> Bool

    private enum PanelRef: Equatable {
        case pane, bottomDrawer, rightDrawer
        var asZoomed: ZoomedPanel {
            switch self {
            case .pane: return .pane
            case .bottomDrawer: return .bottomDrawer
            case .rightDrawer: return .rightDrawer
            }
        }
    }
    private var focusedPanel: PanelRef = .pane

    private var zoomedPanel: PanelRef? { didSet { onOverlayStateChanged?() } }
    var isZoomed: Bool { zoomedPanel != nil }

    private var focusedDrawerSurface: TerminalSurface? {
        switch focusedPanel {
        case .pane: return nil
        case .bottomDrawer: return bottomDrawerSurface
        case .rightDrawer: return rightDrawerSurface
        }
    }

    var onSurfaceEvent: ((TerminalSurface, SurfaceEvent) -> Void)?

    var focusedScrollTarget: (surface: TerminalSurface, panel: PanelHostView)? {
        switch focusedPanel {
        case .pane: return paneCanvas.focusedScrollTarget
        case .bottomDrawer:
            guard let surface = bottomDrawerSurface, let panel = bottomDrawerPanel else { return nil }
            return (surface, panel)
        case .rightDrawer:
            guard let surface = rightDrawerSurface, let panel = rightDrawerPanel else { return nil }
            return (surface, panel)
        }
    }

    private var tileConstraints: [NSLayoutConstraint] = []

    private var bottomDrawerAnimationID = 0
    private var rightDrawerAnimationID = 0

    // Counted so a bottom and a right slide cannot unclip each other early.
    private var activeDrawerSlides = 0

    var onTitleChanged: (() -> Void)? {
        get { paneCanvas.onTitleChanged }
        set { paneCanvas.onTitleChanged = newValue }
    }
    var onLastPaneClosed: ((TerminalCloser) -> Void)? {
        get { paneCanvas.onLastPaneClosed }
        set { paneCanvas.onLastPaneClosed = newValue }
    }

    var onHeaderControl: ((KeyInterceptor.ReservedChord) -> Void)? {
        didSet { paneCanvas.onHeaderControl = onHeaderControl }
    }

    var running: (SurfaceID, TerminalSurface) -> PaneIdentity.Running = { PaneIdentity.running(in: $1) } {
        didSet { paneCanvas.running = running }
    }

    var onPaneTokensReleased: (([Int]) -> Void)? {
        didSet {
            paneCanvas.onPaneTokensReleased = onPaneTokensReleased
            paneFloats.onPaneTokensReleased = onPaneTokensReleased
        }
    }

    var floatPanePresenter: TerminalSurfaceDelegate? {
        get { paneFloats.presenter }
        set { paneFloats.presenter = newValue }
    }

    var pinnedTitle: String?
    var title: String { pinnedTitle ?? liveTitle }
    var liveTitle: String { paneCanvas.title }
    // The folder the tab's name reads, which a focused drawer or web pane does not change: a page's folder only resolves its addresses.
    var paneFolder: URL? { paneCanvas.focusesPage ? nil : paneCanvas.focusedCWD }
    // Falls back to the pane, because nil reads downstream as "no repository".
    var focusedCWD: URL? { focusedDrawerSurface?.currentDirectory ?? paneCanvas.focusedCWD }

    var removedWorktree: () -> WorktreeOrigin? {
        get { paneCanvas.removedWorktree }
        set { paneCanvas.removedWorktree = newValue }
    }

    var sessionCWD: URL? { removedWorktree()?.relocating(focusedCWD) ?? focusedCWD }

    // Not `focusedCWD`: removing a worktree matches the folder the tab was opened for.
    let openedCWD: URL?

    var isSinglePane: Bool { paneCanvas.paneCount == 1 }

    var allSurfaces: [TerminalSurface] {
        paneCanvas.allSurfaces + [bottomDrawerSurface, rightDrawerSurface].compactMap { $0 } + paneFloats.surfaces
    }

    var focusedPaneIsBusy: Bool { paneCanvas.focusedPaneIsBusy }
    // `paneCanvas.focusedLeaf` stays on the last pane while a drawer holds focus, so ask the focused panel.
    var focusedPaneIsVim: Bool {
        switch focusedPanel {
        case .pane: return paneCanvas.focusedPaneIsVim
        case .bottomDrawer, .rightDrawer:
            return drawerToken(focusedPanel).map(NavRegistry.shared.isVim) ?? false
        }
    }

    var hasBusyDrawer: Bool {
        bottomDrawerSurface?.isBusy == true || rightDrawerSurface?.isBusy == true
    }

    var hiddenRunningDrawers: [DrawerEdge] {
        var edges: [DrawerEdge] = []
        if bottomDrawerSurface?.isBusy == true, !isBottomOpen { edges.append(.bottom) }
        if rightDrawerSurface?.isBusy == true, !isRightOpen { edges.append(.right) }
        return edges
    }

    var isDrawerFocused: Bool { focusedPanel != .pane }

    var focusesPage: Bool { paneCanvas.focusesPage }

    var tabChip: ProcessIcon? {
        if let chip = paneCanvas.focusedPageChip { return chip }
        guard let id = paneCanvas.focusedSurfaceID, let surface = paneCanvas.surface(id) else { return nil }
        return running(id, surface).process
    }

    var focusedSurfaceID: SurfaceID? {
        switch focusedPanel {
        case .pane: return paneCanvas.focusedSurfaceID
        case .bottomDrawer: return bottomDrawerSurfaceID
        case .rightDrawer: return rightDrawerSurfaceID
        }
    }

    func isOnScreen(_ surface: SurfaceID) -> Bool {
        if surface == bottomDrawerSurfaceID { return isBottomOpen }
        if surface == rightDrawerSurfaceID { return isRightOpen }
        return paneCanvas.liveSurfaceIDs.contains(surface)
    }

    var drawerSurfaceIDs: (bottom: SurfaceID?, right: SurfaceID?) {
        (bottomDrawerSurfaceID, rightDrawerSurfaceID)
    }

    var surfaceIDs: [SurfaceID] {
        paneCanvas.liveSurfaceIDs + [bottomDrawerSurfaceID, rightDrawerSurfaceID].compactMap { $0 }
            + paneFloats.surfaceIDs
    }

    var paneHandles: [PaneHandle] {
        paneCanvas.paneHandles + [drawerHandle(.bottom), drawerHandle(.right)].compactMap { $0 } + paneFloats.handles
    }

    func isFloatPane(_ surface: SurfaceID) -> Bool { paneFloats.contains(surface: surface) }

    func drawerHandle(_ edge: DrawerEdge) -> PaneHandle? {
        let drawer: (token: Int?, id: SurfaceID?, surface: TerminalSurface?)
        switch edge {
        case .bottom: drawer = (bottomDrawerToken, bottomDrawerSurfaceID, bottomDrawerSurface)
        case .right: drawer = (rightDrawerToken, rightDrawerSurfaceID, rightDrawerSurface)
        }
        guard let token = drawer.token, let surfaceID = drawer.id, let surface = drawer.surface else { return nil }
        return PaneHandle(
            token: token, content: .terminal(surface), location: .drawer(edge), surfaceID: surfaceID,
            cwd: surface.currentDirectory)
    }

    func surface(_ id: SurfaceID) -> TerminalSurface? {
        if id == bottomDrawerSurfaceID { return bottomDrawerSurface }
        if id == rightDrawerSurfaceID { return rightDrawerSurface }
        return paneFloats.surface(id) ?? paneCanvas.surface(id)
    }

    func focus(surface id: SurfaceID) {
        guard !paneFloats.contains(surface: id) else { return }
        guard id != focusedSurfaceID else { return restoreUnifiedFocus() }
        exitZoomIfNeeded()
        if id == bottomDrawerSurfaceID {
            if !isBottomOpen { toggleBottomDrawer() }
            focusDrawer(.bottom)
        } else if id == rightDrawerSurfaceID {
            if !isRightOpen { toggleRightDrawer() }
            focusDrawer(.right)
        } else {
            paneCanvas.focus(surface: id)
        }
    }

    var focusedDrawerIsBusy: Bool { focusedDrawerSurface?.isBusy == true }
    @MainActor var focusedDrawerProgram: String? { focusedDrawerSurface.flatMap(PaneCanvasController.runningProgram) }

    var overlayState: OverlayState {
        OverlayState(
            isBottomOpen: isBottomOpen, isRightOpen: isRightOpen,
            zoomed: zoomedPanel.map(\.asZoomed),
            bottomBusy: bottomDrawerSurface?.isBusy == true,
            rightBusy: rightDrawerSurface?.isBusy == true)
    }
    var onOverlayStateChanged: (() -> Void)?

    var onRequestToast: ((ToastContent) -> Void)?
    var openPagesElsewhere: (() -> [PageAddressList.OpenPage])?
    var onFocusOpenPage: ((Int) -> Void)?
    var onOpenRecentPage: ((RecentPage) -> Void)?
    var onConfirmPageDownload: ((ConfirmPrompt, @escaping (Bool) -> Void) -> Void)? {
        didSet { paneCanvas.onConfirmPageDownload = onConfirmPageDownload }
    }

    var onPaneStartFailed: ((@escaping () -> Void, @escaping () -> Void) -> Void)?

    var onFocusChanged: (() -> Void)?

    // The window frame size, measured from `current`, whose canvas holds every pane at its floor.
    // Nil while a drawer in Focus Mode has detached the canvas, which then keeps a width the window no longer sets.
    func windowSizeHoldingPaneFloors(from current: NSSize) -> NSSize? {
        guard canvas.superview != nil, let room = paneCanvas.roomAboveFloors else { return nil }
        return NSSize(width: current.width - room.width, height: current.height - room.height)
    }

    var onLayoutChanged: (() -> Void)? {
        get { paneCanvas.onLayoutChanged }
        set { paneCanvas.onLayoutChanged = newValue }
    }

    var focusPastLeftEdge: (() -> Bool)?
    var noNeighborHint: ((Direction) -> String?)?

    var onNotification: ((SurfaceID, TerminalNotification) -> Void)?

    var onCommandFinished: ((SurfaceID, TerminalCommandResult) -> Void)?

    var onProgress: ((SurfaceID, TerminalProgress?) -> Void)?

    var onProgramStatus: ((SurfaceID, TerminalProgramStatus?) -> Void)?

    var onTitle: ((SurfaceID, String) -> Void)?

    var onProgramLaunched: ((SurfaceID, String) -> Void)?

    var onSurfacesRegistered: (([SurfaceID]) -> Void)?

    var onSurfacesReleased: (([SurfaceID]) -> Void)?

    var onSurfaceExited: ((TerminalSurface) -> Void)?

    /// A drawer came on screen, so whatever it was asking has now been seen.
    var onSurfaceShown: ((SurfaceID) -> Void)?

    var rightDrawerCommand: String?

    var recipeTab: Int?

    var bottomDrawerCommand: String?

    // A pane already running keeps the environment its shell started with. Only a later start takes a change.
    var workspaceEnv: [String: String] {
        didSet {
            paneCanvas.workspaceEnv = workspaceEnv
            paneFloats.workspaceEnv = workspaceEnv
        }
    }

    let machine: () -> ShellMachine
    // A helper float another machine runs sits in its parent's tab, so its terminal's address names its machine.
    private let floatMachine: (String) -> ShellMachine?

    private let makeSurface: () -> TerminalSurface

    private let startSurface: SurfaceStart

    private let backingScale: CGFloat?

    // Stable across a relaunch, where `TabID` is not: the layout document and its terminals' labels name the tab by it.
    let key: UUID

    init(
        key: UUID = UUID(), initialCWD: URL?, initialCommand: PaneProgram? = nil, env: [String: String] = [:],
        restoring layout: LayoutDocument.Pane? = nil, focusedPane: Int = 0, mainPane: Int? = 0,
        backingScale: CGFloat? = nil, initialPage: PageLaunch? = nil,
        isToolFloatOpen: @escaping () -> Bool = { false },
        machine: @escaping () -> ShellMachine = { .thisMac },
        floatMachine: @escaping (String) -> ShellMachine? = { _ in nil },
        makeSurface: @escaping () -> TerminalSurface = TerminalSurfaceFactory.make,
        startSurface: @escaping SurfaceStart = startSurfaceNow,
        pageFolders: PageFolderServer? = PageFolders.shared
    ) {
        self.key = key
        workspaceEnv = env
        self.machine = machine
        self.floatMachine = floatMachine
        self.startSurface = startSurface
        openedCWD = initialCWD
        self.backingScale = backingScale
        self.isToolFloatOpen = isToolFloatOpen
        self.makeSurface = makeSurface
        paneCanvas = PaneCanvasController(
            initialCWD: initialCWD, initialCommand: initialCommand, env: env, restoring: layout,
            focusedPane: focusedPane, mainPane: initialPage == nil ? mainPane : nil, backingScale: backingScale,
            initialPage: initialPage, isToolFloatOpen: isToolFloatOpen,
            machine: machine, makeSurface: makeSurface, startSurface: startSurface)
        paneCanvas.pageFolders = pageFolders
        paneFloats = PaneFloats(
            env: env, backingScale: backingScale, machine: machine, makeSurface: makeSurface,
            startSurface: startSurface)
        canvas = paneCanvas.canvasView
        canvas.translatesAutoresizingMaskIntoConstraints = false
        super.init()

        content.translatesAutoresizingMaskIntoConstraints = false
        content.wantsLayer = true
        view.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: ChromeMetrics.windowGutter),
            content.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -ChromeMetrics.windowGutter),
            content.topAnchor.constraint(equalTo: view.topAnchor, constant: ChromeMetrics.windowGutter),
            content.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        content.addSubview(canvas)
        relayoutPanels()

        paneCanvas.onFocusChanged = { [weak self] in self?.paneGainedFocus() }
        paneCanvas.onPanesRemoved = { [weak self] closed in self?.pruneNavReturn(closed: closed) }
        paneCanvas.onSocketFocus = { [weak self] dir in self?.navigate(dir) }
        paneCanvas.onZoomEnded = { [weak self] in self?.paneZoomEndedInternally() }
        paneCanvas.onNotification = { [weak self] id, n in self?.onNotification?(id, n) }
        paneCanvas.onCommandFinished = { [weak self] id, result in self?.onCommandFinished?(id, result) }
        paneCanvas.onProgress = { [weak self] id, p in self?.onProgress?(id, p) }
        paneCanvas.onProgramStatus = { [weak self] id, status in self?.onProgramStatus?(id, status) }
        paneCanvas.onTitle = { [weak self] id, title in self?.onTitle?(id, title) }
        paneCanvas.onProgramLaunched = { [weak self] id, command in self?.onProgramLaunched?(id, command) }
        paneCanvas.onSurfacesRegistered = { [weak self] ids in self?.onSurfacesRegistered?(ids) }
        paneCanvas.onSurfacesReleased = { [weak self] ids in self?.onSurfacesReleased?(ids) }
        paneCanvas.onSurfaceExited = { [weak self] s in self?.onSurfaceExited?(s) }
        paneCanvas.onSurfaceEvent = { [weak self] surface, event in
            self?.onSurfaceEvent?(surface, event)
        }
        paneCanvas.onSurfaceStartFailed = { [weak self] retry, close in self?.onPaneStartFailed?(retry, close) }
        paneCanvas.onRequestToast = { [weak self] content in self?.onRequestToast?(content) }
        paneCanvas.openPagesElsewhere = { [weak self] in self?.openPagesElsewhere?() ?? [] }
        paneCanvas.onFocusOpenPage = { [weak self] in self?.onFocusOpenPage?($0) }
        paneCanvas.onOpenRecentPage = { [weak self] in self?.onOpenRecentPage?($0) }
        wireFloats()
    }

    private func wireFloats() {
        paneFloats.onNotification = { [weak self] id, n in self?.onNotification?(id, n) }
        paneFloats.onCommandFinished = { [weak self] id, result in self?.onCommandFinished?(id, result) }
        paneFloats.onProgress = { [weak self] id, p in self?.onProgress?(id, p) }
        paneFloats.onProgramStatus = { [weak self] id, status in self?.onProgramStatus?(id, status) }
        paneFloats.onTitle = { [weak self] id, title in self?.onTitle?(id, title) }
        paneFloats.onRecordLoaded = { [weak self] surface, changedLayout in
            self?.onSurfaceEvent?(surface, .recordLoaded)
            if changedLayout { self?.onLayoutChanged?() }
        }
        paneFloats.onFolderChanged = { [weak self] in self?.onLayoutChanged?() }
        paneFloats.onProgramLaunched = { [weak self] id, command in self?.onProgramLaunched?(id, command) }
        paneFloats.onSurfacesRegistered = { [weak self] ids in self?.onSurfacesRegistered?(ids) }
        paneFloats.onSurfacesReleased = { [weak self] ids in self?.onSurfacesReleased?(ids) }
        paneFloats.onSurfaceExited = { [weak self] s in self?.onSurfaceExited?(s) }
        paneFloats.onSurfaceStartFailed = { [weak self] retry, close in self?.onPaneStartFailed?(retry, close) }
    }

    private func paneZoomEndedInternally() {
        if zoomedPanel == .pane {
            zoomedPanel = nil
            relayoutPanels()
        }
    }

    func start() { paneCanvas.start() }

    // A float showing a terminal the tree now holds, as another Mac placed it, hands that terminal to the tree.
    func apply(
        _ tab: LayoutDocument.Tab, floatArea: NSSize, address: (TerminalSurface) -> String?,
        detach: ([TerminalSurface]) -> Void, reattaching: (LayoutDocument.Terminal) -> LayoutDocument.Terminal,
        adopting: (LayoutDocument.Terminal) -> LayoutDocument.Terminal
    ) {
        pinnedTitle = tab.name
        let inTree = Set(tab.panes.terminals.compactMap(\.terminal))
        let moving = paneFloats.handles.compactMap { float in
            float.surface.flatMap(address).flatMap { inTree.contains($0) ? (float, $0) : nil }
        }
        let movedTokens = Dictionary(moving.map { ($0.1, $0.0.token) }) { first, _ in first }
        if !moving.isEmpty { detach(moving.compactMap(\.0.surface)) }
        for (float, _) in moving { paneFloats.close(token: float.token, by: .agent) }
        let attached = Set(paneCanvas.allSurfaces.compactMap(address))
        let panes = tab.panes.mapTerminals { terminal in
            guard terminal.terminal.map(attached.contains) != true else { return terminal }
            var moved = terminal
            if moved.pane == nil { moved.pane = terminal.terminal.flatMap { movedTokens[$0] } }
            return reattaching(moved)
        }
        paneCanvas.apply(panes, address: address, detach: detach)
        if let recipe = tab.recipe { paneCanvas.mainPaneIndex = recipe.mainPane }
        var shown = Set(allSurfaces.compactMap(address))
        func unshown(_ terminal: LayoutDocument.Terminal?) -> LayoutDocument.Terminal? {
            guard let terminal, let at = terminal.terminal, shown.insert(at).inserted else { return nil }
            return terminal
        }
        if bottomDrawerSurface == nil, let bottom = unshown(tab.drawers.bottom) {
            restoreDrawers(LayoutDocument.Drawers(bottom: adopting(bottom)), view: nil)
        }
        if rightDrawerSurface == nil, let right = unshown(tab.drawers.right) {
            restoreDrawers(LayoutDocument.Drawers(right: adopting(right)), view: nil)
        }
        for float in tab.floats {
            guard let pane = unshown(float.pane) else { continue }
            restoreFloats([LayoutDocument.Float(pane: adopting(pane))], in: floatArea)
        }
    }

    func restoreFloats(_ floats: [LayoutDocument.Float], in area: NSSize) {
        for float in floats {
            let token = openFloatPane(
                running: nil, cwd: float.pane.cwd.map { URL(fileURLWithPath: $0) }, in: area,
                restoring: float.pane.pane, terminal: float.pane.terminal)
            guard let record = float.pane.record else { continue }
            updateRecord(pane: token) { record.apply(to: &$0) }
        }
    }

    func layout(address: (TerminalSurface) -> String?) -> LayoutDocument.Tab {
        func terminal(_ surface: TerminalSurface?) -> LayoutDocument.Terminal? {
            surface.map { LayoutDocument.Terminal(cwd: $0.currentDirectory?.path, terminal: address($0)) }
        }
        return LayoutDocument.Tab(
            key: key, name: pinnedTitle, panes: paneCanvas.layout(address: address),
            drawers: LayoutDocument.Drawers(
                bottom: terminal(bottomDrawerSurface), right: terminal(rightDrawerSurface)),
            floats: paneFloats.handles.map {
                LayoutDocument.Float(
                    pane: LayoutDocument.Terminal(
                        cwd: $0.cwd?.path, terminal: $0.surface.flatMap(address), record: $0.record))
            },
            recipe: recipeTab.map { LayoutDocument.Recipe(tab: $0, mainPane: paneCanvas.mainPaneIndex) })
    }
    func split(_ axis: SplitAxis) {
        if isZoomed {
            toastZoomBlocked("split")
            return
        }
        paneCanvas.split(axis)
    }

    func splitRefusal(pane token: Int, axis: SplitAxis) -> PaneSplitResult? {
        if isZoomed { return .focusMode }
        return paneCanvas.hasRoomToSplit(token: token, axis: axis) ? nil : .tooSmall
    }

    func split(
        pane token: Int, axis: SplitAxis, command: PaneProgram?, cwd: URL?, restoring restored: Int? = nil
    ) -> PaneSplitResult {
        if let refusal = splitRefusal(pane: token, axis: axis) { return refusal }
        return paneCanvas.split(token: token, axis: axis, command: command, cwd: cwd, restoring: restored).map {
            .opened(token: $0)
        } ?? .tooSmall
    }

    func treePane(showing address: String, of addressOf: (TerminalSurface) -> String?) -> PaneHandle? {
        paneCanvas.paneHandles.first { $0.surface.flatMap(addressOf) == address }
    }

    var pageHandles: [PaneHandle] { paneCanvas.pageHandles + pageFloats.handles }

    func closePageFloat() -> Bool { pageFloats.closeTopmost() }

    func openFloatPage(_ address: String, cwd: URL?, record: PaneRecord) -> Int {
        pageFloats.open(address, cwd: cwd ?? sessionCWD, record: record)
    }

    private func makePageFloats() -> PageFloats {
        let floats = PageFloats(
            host: content, folders: paneCanvas.pageFolders, workspace: openedCWD, favicons: paneCanvas.pageFavicons,
            history: paneCanvas.pageHistory, machine: machine)
        floats.onShown = { [weak self] in self?.yieldFocusToFloat() }
        floats.onTopClosed = { [weak self] in self?.restoreUnifiedFocus() }
        floats.onPaneTokensReleased = { [weak self] tokens in self?.onPaneTokensReleased?(tokens) }
        floats.onConfirmPageDownload = { [weak paneCanvas] page, name, site, answer in
            guard let paneCanvas else { return answer(false) }
            paneCanvas.page(page, confirmDownload: name, from: site, answer: answer)
        }
        floats.onRequestToast = { [weak self] content in self?.onRequestToast?(content) }
        floats.openPagesElsewhere = { [weak self] in self?.openPagesElsewhere?() ?? [] }
        floats.onFocusOpenPage = { [weak self] in self?.onFocusOpenPage?($0) }
        floats.onOpenRecentPage = { [weak self] in self?.onOpenRecentPage?($0) }
        return floats
    }

    func openPage(_ address: String, beside token: Int, toward side: Direction, cwd: URL?, record: PaneRecord) -> Int? {
        paneCanvas.openPage(address, beside: token, toward: side, cwd: cwd, record: record)
    }

    func focusPane(token: Int) {
        if pageFloats.contains(token: token) { return pageFloats.focus(token: token) }
        if zoomedPanel != .pane || paneCanvas.focusedPaneToken != token { exitZoomIfNeeded(animated: false) }
        paneCanvas.focus(token: token)
    }

    func openWebPane(_ address: String, toward side: Direction) {
        if isZoomed { return toastZoomBlocked("open a web pane") }
        guard let anchor = paneCanvas.focusedPaneToken,
            let token = paneCanvas.openPage(address, beside: anchor, toward: side, cwd: nil, record: PaneRecord())
        else { return NSSound.beep() }
        paneCanvas.focus(token: token)
        if address.isEmpty { editAddress(ofPage: token) }
    }

    func editAddress(ofPage token: Int) { paneCanvas.editAddress(ofPage: token) }

    func close(pane token: Int, by closer: TerminalCloser) {
        if paneFloats.contains(token: token) { return paneFloats.close(token: token, by: closer) }
        if pageFloats.contains(token: token) { return pageFloats.close(token: token) }
        paneCanvas.close(token: token, by: closer)
    }

    func updateRecord(pane token: Int, _ change: (inout PaneRecord) -> Void) {
        if paneFloats.contains(token: token) { return paneFloats.updateRecord(token: token, change) }
        paneCanvas.updateRecord(token: token, change)
    }

    func isFloatPane(token: Int) -> Bool { paneFloats.contains(token: token) || pageFloats.contains(token: token) }

    // Starts hidden, sized to the card the window will show it in, so showing it does not reflow it.
    func openFloatPane(
        running program: PaneProgram?, cwd: URL?, in area: NSSize, restoring token: Int? = nil,
        terminal address: String? = nil
    ) -> Int {
        let size = area.width > 0 && area.height > 0 ? ToolFloat.paneContentSize(in: area) : nil
        return paneFloats.open(
            running: program, cwd: cwd ?? sessionCWD, size: size, restoring: token, on: address.flatMap(floatMachine))
    }

    @discardableResult func closeFocused() -> Bool {
        exitZoomIfNeeded()
        return paneCanvas.closeFocused()
    }

    func closeFocusedDrawer() {
        switch focusedPanel {
        case .pane: return
        case .bottomDrawer: closeDrawer(.bottom, by: .user)
        case .rightDrawer: closeDrawer(.right, by: .user)
        }
    }
    func focusActivePane() { paneCanvas.focusActivePane() }

    func takeRecipe(_ tab: Workspace.Tab?, at index: Int?) {
        recipeTab = tab == nil ? nil : index
        rightDrawerCommand = tab?.right
        bottomDrawerCommand = tab?.bottom
    }

    func isMainPane(token: Int) -> Bool { paneCanvas.isMainPane(token: token) }

    func rerunningMainPane(token: Int, command: String?) -> TerminalSurfaceConfig? {
        paneCanvas.rerunningMainPane(token: token, command: command)
    }

    func applyRecipe(_ tab: Workspace.Tab, focus: Workspace.Region) {
        if tab.right != nil, !isRightOpen { toggleRightDrawer() }
        if tab.bottom != nil, !isBottomOpen { toggleBottomDrawer() }
        switch focus {
        case .right where isRightOpen: focusDrawer(.right)
        case .bottom where isBottomOpen: focusDrawer(.bottom)
        default: focusActivePane()
        }
    }

    // A drawer that never reported a folder opens in the tab's, as a new drawer does.
    func restoreDrawers(_ drawers: LayoutDocument.Drawers, view: LayoutViewMemory.Tab?) {
        if let bottom = drawers.bottom {
            _ = ensureBottomDrawerPanel(restoring: bottom)
            isBottomOpen = view?.bottomDrawerOpen ?? false
        }
        if let right = drawers.right {
            _ = ensureRightDrawerPanel(restoring: right)
            isRightOpen = view?.rightDrawerOpen ?? false
        }
        relayoutPanels()
    }

    func layoutView(address: (TerminalSurface) -> String?) -> LayoutViewMemory.Tab {
        LayoutViewMemory.Tab(
            key: key, focusedPane: paneCanvas.focusedSurface.flatMap(address), bottomDrawerOpen: isBottomOpen,
            rightDrawerOpen: isRightOpen)
    }

    func yieldFocusToFloat() {
        isYieldedToFloat = true
        paneCanvas.setPanesFocused(false)
        syncDrawerFocus()
    }

    func shutdown(by closer: TerminalCloser, keepingPageImages: Bool = false) {
        paneFloats.shutdown(by: closer)
        pageFloats.shutdown()
        paneCanvas.shutdown(by: closer, keepingPageImages: keepingPageImages)
        bottomDrawerSurface?.terminate(by: closer)
        bottomDrawerSurface = nil
        unregisterDrawerToken(.bottomDrawer)
        rightDrawerSurface?.terminate(by: closer)
        rightDrawerSurface = nil
        unregisterDrawerToken(.rightDrawer)
    }

    func drawerStartsTerminal(_ edge: DrawerEdge) -> Bool {
        switch edge {
        case .bottom: bottomDrawerPanel == nil
        case .right: rightDrawerPanel == nil
        }
    }

    func startDrawer(_ edge: DrawerEdge, command: String?, cwd: URL?, start: SurfaceStart? = nil) {
        switch edge {
        case .bottom: _ = ensureBottomDrawerPanel(running: command, in: cwd, start: start)
        case .right: _ = ensureRightDrawerPanel(running: command, in: cwd, start: start)
        }
    }

    func toggleBottomDrawer() {
        if isZoomed, zoomedPanel != .bottomDrawer { return zoomDrawer(.bottom) }
        exitZoomIfNeeded(animated: false)
        isBottomOpen.toggle()
        syncPanelsShareScreen()
        let animate = !Motion.isReduceMotionEnabled() && view.window != nil
        if isBottomOpen {
            _ = ensureBottomDrawerPanel()
            if animate { animateBottomDrawer(opening: true) } else { relayoutPanels() }
            focusDrawer(.bottom)
        } else {
            if animate { animateBottomDrawer(opening: false) } else { relayoutPanels() }
            if focusedPanel == .bottomDrawer { restoreFocusAfterClosingDrawer(otherOpen: isRightOpen, other: .right) }
        }
    }

    private func ensureBottomDrawerPanel(
        restoring restored: LayoutDocument.Terminal? = nil, running program: String? = nil, in folder: URL? = nil,
        start: SurfaceStart? = nil
    ) -> PanelHostView {
        if let existing = bottomDrawerPanel { return existing }
        let command = restored == nil ? program ?? bottomDrawerCommand.flatMap { $0 == "shell" ? nil : $0 } : nil
        let surface = makeSurface()
        surface.delegate = self
        let token = registerDrawerToken(.bottomDrawer, restoring: restored?.pane)
        bottomDrawerToken = token
        let surfaceID = SurfaceIDs.mint()
        bottomDrawerSurfaceID = surfaceID
        onSurfacesRegistered?([surfaceID])
        let cwd = restored?.cwd.map { URL(fileURLWithPath: $0) } ?? folder ?? sessionCWD
        bottomDrawerSurface = surface
        let panel = makeDrawerPanel(edge: .bottom, surface: surface, id: surfaceID)
        bottomDrawerPanel = panel
        (start ?? startSurface)(surface, surfaceID, drawerConfig(command: command, token: token, cwd: cwd), [:])
        announceLaunch(surfaceID, command)
        return panel
    }

    private func announceLaunch(_ surface: SurfaceID, _ command: String?) {
        guard let command else { return }
        onProgramLaunched?(surface, command)
    }

    private func drawerConfig(command: String?, token: Int, cwd: URL?) -> TerminalSurfaceConfig {
        let env = PaneEnvironment.variables(base: workspaceEnv, token: token)
        var config =
            if let command {
                ShellLaunch.program(command, cwd: cwd, env: env, on: machine())
            } else {
                ShellLaunch.shell(cwd: cwd, env: env, on: machine())
            }
        config.backingScale = backingScale
        return config
    }

    private func drawerToken(_ panel: PanelRef) -> Int? {
        switch panel {
        case .bottomDrawer: return bottomDrawerToken
        case .rightDrawer: return rightDrawerToken
        case .pane: return nil
        }
    }

    private func registerDrawerToken(_ panel: PanelRef, restoring: Int? = nil) -> Int {
        let token = NavRegistry.shared.mintToken(restoring: restoring)
        NavRegistry.shared.register(token: token) { [weak self] dir in
            guard let self, self.focusedPanel == panel, self.drawerToken(panel) == token else { return }
            self.navigate(dir)
        }
        return token
    }

    private func unregisterDrawerToken(_ panel: PanelRef) {
        switch panel {
        case .bottomDrawer:
            bottomDrawerToken.map { onPaneTokensReleased?([$0]) }
            bottomDrawerToken.map(NavRegistry.shared.unregister)
            bottomDrawerToken = nil
            bottomDrawerSurfaceID.map { onSurfacesReleased?([$0]) }
            bottomDrawerSurfaceID = nil
        case .rightDrawer:
            rightDrawerToken.map { onPaneTokensReleased?([$0]) }
            rightDrawerToken.map(NavRegistry.shared.unregister)
            rightDrawerToken = nil
            rightDrawerSurfaceID.map { onSurfacesReleased?([$0]) }
            rightDrawerSurfaceID = nil
        case .pane:
            break
        }
    }

    func toggleRightDrawer() {
        if isZoomed, zoomedPanel != .rightDrawer { return zoomDrawer(.right) }
        exitZoomIfNeeded(animated: false)
        isRightOpen.toggle()
        syncPanelsShareScreen()
        let animate = !Motion.isReduceMotionEnabled() && view.window != nil
        if isRightOpen {
            _ = ensureRightDrawerPanel()
            if animate { animateRightDrawer(opening: true) } else { relayoutPanels() }
            focusDrawer(.right)
        } else {
            if animate { animateRightDrawer(opening: false) } else { relayoutPanels() }
            if focusedPanel == .rightDrawer { restoreFocusAfterClosingDrawer(otherOpen: isBottomOpen, other: .bottom) }
        }
    }

    private func ensureRightDrawerPanel(
        restoring restored: LayoutDocument.Terminal? = nil, running program: String? = nil, in folder: URL? = nil,
        start: SurfaceStart? = nil
    ) -> PanelHostView {
        if let existing = rightDrawerPanel { return existing }
        let command = restored == nil ? program ?? rightDrawerCommand.flatMap { $0 == "shell" ? nil : $0 } : nil
        let surface = makeSurface()
        surface.delegate = self
        let token = registerDrawerToken(.rightDrawer, restoring: restored?.pane)
        rightDrawerToken = token
        let surfaceID = SurfaceIDs.mint()
        rightDrawerSurfaceID = surfaceID
        onSurfacesRegistered?([surfaceID])
        let cwd = restored?.cwd.map { URL(fileURLWithPath: $0) } ?? folder ?? sessionCWD
        rightDrawerSurface = surface
        let panel = makeDrawerPanel(edge: .right, surface: surface, id: surfaceID)
        rightDrawerPanel = panel
        (start ?? startSurface)(surface, surfaceID, drawerConfig(command: command, token: token, cwd: cwd), [:])
        announceLaunch(surfaceID, command)
        return panel
    }

    func restoreUnifiedFocus() {
        if pageFloats.focusTopmost() { return }
        switch focusedPanel {
        case .pane: paneCanvas.focusActivePane()
        case .bottomDrawer: focusDrawer(.bottom)
        case .rightDrawer: focusDrawer(.right)
        }
    }

    private func makeDrawerPanel(edge: DrawerEdge, surface: TerminalSurface, id: SurfaceID) -> PanelHostView {
        let header = PaneHeader(
            content: drawerContent(surface, id: id),
            controls: [edge == .bottom ? .hideBottomDrawer : .hideRightDrawer, .focusMode, .close],
            onControl: { [weak self] control in
                guard let self else { return }
                switch control {
                case .hideBottomDrawer, .hideRightDrawer:
                    guard edge == .bottom ? isBottomOpen : isRightOpen else { return }
                default:
                    focusDrawer(edge)
                }
                control.chord.map { self.onHeaderControl?($0) }
            })
        header.showNotices(of: surface)
        let panel = PanelHostView(
            content: surface.view,
            header: header,
            onFocusRequest: { [weak self] in self?.focusDrawer(edge) })
        panel.translatesAutoresizingMaskIntoConstraints = false
        return panel
    }

    private func drawerContent(_ surface: TerminalSurface, id: SurfaceID) -> PaneHeader.Content {
        PaneIdentity.header(named: nil, running: running(id, surface), directory: surface.currentDirectory)
    }

    func refreshHeaders() {
        paneCanvas.refreshHeaders()
        refreshDrawerHeader(bottomDrawerPanel, bottomDrawerSurface, bottomDrawerSurfaceID)
        refreshDrawerHeader(rightDrawerPanel, rightDrawerSurface, rightDrawerSurfaceID)
    }

    private func refreshDrawerHeader(_ panel: PanelHostView?, _ surface: TerminalSurface?, _ id: SurfaceID?) {
        guard let header = panel?.header, let surface, let id else { return }
        header.content = drawerContent(surface, id: id)
    }

    private func focusDrawer(_ edge: DrawerEdge) {
        let surface: TerminalSurface?
        switch edge {
        case .bottom:
            focusedPanel = .bottomDrawer
            surface = bottomDrawerSurface
        case .right:
            focusedPanel = .rightDrawer
            surface = rightDrawerSurface
        }
        isYieldedToFloat = false
        paneCanvas.setPanesFocused(false)
        surface?.focus()
        syncDrawerFocus()
        onFocusChanged?()
    }

    func setFocusBorderVisible(_ visible: Bool) {
        focusBorderIsVisible = visible
        paneCanvas.setFocusBorderVisible(visible)
        syncDrawerFocus()
    }

    private var focusBorderIsVisible = true
    private var panelsShareScreen = false

    func setHoldsKeyFocus(_ holds: Bool) {
        holdsKeyFocus = holds
        paneCanvas.setHoldsKeyFocus(holds)
        syncDrawerFocus()
    }

    private var holdsKeyFocus = true
    private var isYieldedToFloat = false

    func setFocusedSurfaceRendersFocused(_ focused: Bool) {
        focusedSurfaceRendersFocused = focused
        paneCanvas.setFocusedSurfaceRendersFocused(focused)
        syncDrawerFocus()
    }

    // Stored for the drawers, which have no canvas to hold it: `syncDrawerFocus` runs on more than focus moves.
    private var focusedSurfaceRendersFocused = true

    private var effectiveZoom: PanelRef? {
        zoomedPanel.flatMap { zoomedView($0) != nil ? $0 : nil }
    }

    // Read from where the drawers are headed, not what is attached, so the border settles before a slide does.
    private func syncPanelsShareScreen() {
        panelsShareScreen = effectiveZoom == nil && (isBottomOpen || isRightOpen)
        paneCanvas.setSharesScreen(panelsShareScreen)
        syncDrawerFocus()
    }

    private func syncDrawerFocus() {
        let focused = isYieldedToFloat ? nil : focusedPanel
        let renders = focusedSurfaceRendersFocused && holdsKeyFocus
        let showsBorder = focusBorderIsVisible && panelsShareScreen
        bottomDrawerPanel?.isFocused = showsBorder && focused == .bottomDrawer
        rightDrawerPanel?.isFocused = showsBorder && focused == .rightDrawer
        bottomDrawerSurface?.setFocused(renders && focused == .bottomDrawer)
        rightDrawerSurface?.setFocused(renders && focused == .rightDrawer)
    }

    private func restoreFocusAfterClosingDrawer(otherOpen: Bool, other: DrawerEdge) {
        if otherOpen { focusDrawer(other) } else { paneCanvas.focusActivePane() }
    }

    private func paneGainedFocus() {
        focusedPanel = .pane
        isYieldedToFloat = false
        paneCanvas.setPanesFocused(true)
        syncDrawerFocus()
        onFocusChanged?()
    }

    func toggleZoom() {
        guard !isToolFloatOpen() else { return }
        if isZoomed {
            exitZoom()
            return
        }
        switch focusedPanel {
        case .pane:
            guard paneCanvas.canEnterFocusMode else {
                toastFocusModeUnavailable()
                return
            }
            zoomedPanel = .pane
            relayoutPanels()
            view.layoutSubtreeIfNeeded()
            paneCanvas.zoomFocusedLeaf(resizesCanvas: isBottomOpen || isRightOpen)
        case .bottomDrawer:
            guard isBottomOpen, let panel = bottomDrawerPanel else { return }
            panel.isZoomed = true
            zoomedPanel = .bottomDrawer
            relayoutPanels()
            popZoom(panel, growing: true)
        case .rightDrawer:
            guard isRightOpen, let panel = rightDrawerPanel else { return }
            panel.isZoomed = true
            zoomedPanel = .rightDrawer
            relayoutPanels()
            popZoom(panel, growing: true)
        }
    }

    // Unanimated when a drawer slide follows, so one motion carries the change.
    private func exitZoom(animated: Bool = true) {
        switch zoomedPanel {
        case .pane:
            zoomedPanel = nil
            relayoutPanels()
            view.layoutSubtreeIfNeeded()
            paneCanvas.unzoom(resizesCanvas: isBottomOpen || isRightOpen, animated: animated)
        case .bottomDrawer:
            bottomDrawerPanel?.isZoomed = false
            rightDrawerPanel?.isZoomed = false
            zoomedPanel = nil
            relayoutPanels()
            if animated, let panel = bottomDrawerPanel { popZoom(panel, growing: false) }
        case .rightDrawer:
            bottomDrawerPanel?.isZoomed = false
            rightDrawerPanel?.isZoomed = false
            zoomedPanel = nil
            relayoutPanels()
            if animated, let panel = rightDrawerPanel { popZoom(panel, growing: false) }
        case nil: return
        }
    }

    private func popZoom(_ view: NSView, growing: Bool) {
        view.superview?.layoutSubtreeIfNeeded()
        Motion.zoomPop(view, growing: growing)
    }

    @discardableResult func exitZoomIfNeeded(animated: Bool = true) -> Bool {
        if isZoomed {
            exitZoom(animated: animated)
            return true
        }
        return false
    }

    // In Focus Mode a drawer open behind the zoom looks closed, so either one comes up zoomed, in one pop.
    private func zoomDrawer(_ edge: DrawerEdge) {
        let fromPane = zoomedPanel == .pane
        let panel: PanelHostView
        switch edge {
        case .bottom:
            isBottomOpen = true
            panel = ensureBottomDrawerPanel()
        case .right:
            isRightOpen = true
            panel = ensureRightDrawerPanel()
        }
        bottomDrawerPanel?.isZoomed = edge == .bottom
        rightDrawerPanel?.isZoomed = edge == .right
        zoomedPanel = edge == .bottom ? .bottomDrawer : .rightDrawer
        relayoutPanels()
        if fromPane { paneCanvas.unzoom(animated: false) }
        focusDrawer(edge)
        popZoom(panel, growing: true)
    }

    private var zoomBlockToasts = ToastThrottle<String>()

    private var focusUnavailableToasts = ToastThrottle<Bool>()

    private var noNeighborToasts = ToastThrottle<Direction>()

    private static var focusModeChord: String {
        Chord.displayed(.toggleZoom, in: GeneralConfig.current.keymap)?.displayGlyph ?? "Focus Mode"
    }

    private func toastZoomBlocked(_ verb: String) {
        guard zoomBlockToasts.allows(verb) else { return }
        onRequestToast?(Self.zoomBlockedToast(verb))
    }

    static func zoomBlockedToast(_ verb: String) -> ToastContent {
        ToastContent(variant: .info, title: "Focus Mode", message: "Exit Focus Mode (\(focusModeChord)) to \(verb).")
    }

    private func toastFocusModeUnavailable() {
        guard focusUnavailableToasts.allows() else { return }
        onRequestToast?(Self.focusModeUnavailableToast)
    }

    static let focusModeUnavailableToast = ToastContent(
        variant: .info, title: "Focus Mode", message: "Focus Mode needs a second pane or an open drawer.")

    func toastNoNeighbor(_ direction: Direction) {
        guard noNeighborToasts.allows(direction) else { return }
        onRequestToast?(Self.noNeighborToast(direction, hint: noNeighborHint?(direction)))
    }

    static func noNeighborToast(_ direction: Direction, hint: String?) -> ToastContent {
        let action: KeyInterceptor.ReservedChord
        let word: String
        switch direction {
        case .left:
            action = .navLeft
            word = "left"
        case .right:
            action = .navRight
            word = "right"
        case .up:
            action = .navUp
            word = "up"
        case .down:
            action = .navDown
            word = "down"
        }
        return ToastContent(
            variant: .info,
            title: CommandCatalog.title(for: action),
            message: "No pane \(word) to focus\(hint.map { "\n\($0)" } ?? "")")
    }

    // Pane leaf ids are non-negative, so drawer sentinels cannot collide with them.
    private static let bottomDrawerID = PaneID(Int.min)
    private static let rightDrawerID = PaneID(Int.min + 1)

    private var navReturn: [PaneID: [Direction: PaneID]] = [:]

    // In Focus Mode nothing else is on screen, so left reaches the docked sidebar as from a left-edge pane, keeping the zoom.
    func navigate(_ direction: Direction) {
        if isZoomed {
            if direction == .left, focusPastLeftEdge?() == true { return }
            toastZoomBlocked("navigate")
            return
        }
        var frames = paneCanvas.leafFrames(in: content)
        if isBottomOpen, let panel = bottomDrawerPanel {
            frames[Self.bottomDrawerID] = flippedFrame(of: panel)
        }
        if isRightOpen, let panel = rightDrawerPanel {
            frames[Self.rightDrawerID] = flippedFrame(of: panel)
        }

        let origin = currentPanelID
        let remembered = navReturn[origin]?[direction]
        let target =
            (remembered.map { isPanel($0, inDirection: direction, from: origin, frames: frames) } == true)
            ? remembered
            : nearestLeaf(from: origin, frames: frames, direction: direction)
        guard let target else {
            if direction == .left, focusPastLeftEdge?() == true { return }
            toastNoNeighbor(direction)
            return
        }

        navReturn[target, default: [:]][direction.opposite] = origin
        focusPanel(target)
    }

    func cyclePane(_ delta: Int) {
        if isZoomed {
            toastZoomBlocked("cycle")
            return
        }
        var order = paneCanvas.orderedLeafIDs
        if isBottomOpen { order.append(Self.bottomDrawerID) }
        if isRightOpen { order.append(Self.rightDrawerID) }
        guard order.count > 1, let i = order.firstIndex(of: currentPanelID) else { return }
        focusPanel(order[(i + delta + order.count) % order.count])
    }

    private func pruneNavReturn(closed: [PaneID]) {
        navReturn = Self.navReturnPruned(navReturn, removing: Set(closed))
    }

    static func navReturnPruned(
        _ map: [PaneID: [Direction: PaneID]], removing closed: Set<PaneID>
    ) -> [PaneID: [Direction: PaneID]] {
        var result: [PaneID: [Direction: PaneID]] = [:]
        for (origin, inner) in map where !closed.contains(origin) {
            let kept = inner.filter { !closed.contains($0.value) }
            if !kept.isEmpty { result[origin] = kept }
        }
        return result
    }

    private var currentPanelID: PaneID {
        switch focusedPanel {
        case .pane: return paneCanvas.focusedLeafID
        case .bottomDrawer: return Self.bottomDrawerID
        case .rightDrawer: return Self.rightDrawerID
        }
    }

    private func focusPanel(_ id: PaneID) {
        if id == Self.bottomDrawerID {
            focusDrawer(.bottom)
        } else if id == Self.rightDrawerID {
            focusDrawer(.right)
        } else {
            paneCanvas.focusLeaf(id)
        }
    }

    // PaneKit's `lies`, not center offset, which let the right drawer pass as "up" from the bottom one.
    private func isPanel(
        _ candidate: PaneID, inDirection direction: Direction,
        from origin: PaneID, frames: [PaneID: CGRect]
    ) -> Bool {
        lies(candidate, inDirection: direction, from: origin, frames: frames)
    }

    func resize(_ direction: Direction) {
        if isZoomed {
            toastZoomBlocked("resize")
            return
        }
        switch focusedPanel {
        case .pane:
            paneCanvas.resize(direction)
        case .bottomDrawer:
            let axis = content.bounds.height
            switch direction {
            case .up: bottomDrawerRatio = nudgedDrawerRatio(bottomDrawerRatio, by: Self.drawerResizeStep, along: axis)
            case .down:
                bottomDrawerRatio = nudgedDrawerRatio(bottomDrawerRatio, by: -Self.drawerResizeStep, along: axis)
            case .left, .right:
                NSSound.beep()
                return
            }
            relayoutPanels()
        case .rightDrawer:
            let axis = content.bounds.width
            switch direction {
            case .left: rightDrawerRatio = nudgedDrawerRatio(rightDrawerRatio, by: Self.drawerResizeStep, along: axis)
            case .right: rightDrawerRatio = nudgedDrawerRatio(rightDrawerRatio, by: -Self.drawerResizeStep, along: axis)
            case .up, .down:
                NSSound.beep()
                return
            }
            relayoutPanels()
        }
    }

    private func nudgedDrawerRatio(_ ratio: CGFloat, by deltaPixels: CGFloat, along axis: CGFloat) -> CGFloat {
        guard axis > 0 else { return ratio }
        let ceiling = max(Self.minDrawerExtent, axis * Self.maxDrawerFraction)
        let extent = min(max(ratio * axis + deltaPixels, Self.minDrawerExtent), ceiling)
        return extent / axis
    }

    private func flippedFrame(of panel: NSView) -> CGRect { PaneGeometry.flipped(panel, in: content) }

    // A drawer or float is measured in `root`, the window's content view unless a test passes its own.
    func geometry(in root: NSView? = nil, shownFloat: SurfaceID? = nil) -> PaneGeometry {
        view.layoutSubtreeIfNeeded()
        let drawsCanvas = canvas.superview != nil
        var byToken = [Int: PaneGeometry.Placed]()
        if drawsCanvas {
            byToken = paneCanvas.paneFrames().mapValues { PaneGeometry.Placed(frame: $0, inWindow: false) }
        }
        if let root = root ?? view.window?.contentView {
            for pane in paneHandles {
                let isDrawn =
                    switch pane.location {
                    case .tree: false
                    case .drawer: pane.surfaceID.map(isOnScreen) == true
                    case .float: pane.surfaceID == shownFloat
                    }
                guard isDrawn, let chrome = pane.surface.flatMap({ PaneGeometry.chrome(of: $0.view) }),
                    chrome.isDescendant(of: root)
                else {
                    continue
                }
                byToken[pane.token] = PaneGeometry.Placed(frame: PaneGeometry.flipped(chrome, in: root), inWindow: true)
            }
        }
        return PaneGeometry(canvas: drawsCanvas ? canvas.bounds.size : nil, byToken: byToken)
    }

    enum ResizeRefusal: Error {
        case focusMode, noSplit, drawer, float
    }

    func resize(token: Int, axis: SplitAxis, to size: PaneExtent) -> Result<CGRect, ResizeRefusal> {
        switch paneHandles.first(where: { $0.token == token })?.location {
        case .drawer?: return .failure(.drawer)
        case .float?: return .failure(.float)
        case .tree?, nil: break
        }
        guard !isZoomed else { return .failure(.focusMode) }
        guard paneCanvas.resize(token: token, axis: axis, to: size),
            let placed = geometry().byToken[token]
        else { return .failure(.noSplit) }
        return .success(placed.frame)
    }

    func layOutUnmounted(in frame: CGRect) {
        guard view.window == nil, !frame.isEmpty else { return }
        view.frame = frame
        view.layoutSubtreeIfNeeded()
    }

    private func zoomedView(_ ref: PanelRef) -> NSView? {
        switch ref {
        case .pane: return canvas
        case .bottomDrawer: return bottomDrawerPanel
        case .rightDrawer: return rightDrawerPanel
        }
    }

    // Detached, not `isHidden`: a hidden view collapses to 0x0, resizing its PTY to 0 columns and crashing TUIs.
    private func setAttached(_ view: NSView, _ attached: Bool) {
        if attached {
            if view.superview !== content { content.addSubview(view) }
        } else if view.superview === content {
            view.removeFromSuperview()
        }
    }

    func reapplyChromeLayout() {
        paneCanvas.reapplyChromeLayout()
        bottomDrawerPanel?.reapplyChromeLayout()
        rightDrawerPanel?.reapplyChromeLayout()
        relayoutPanels()
        view.layoutSubtreeIfNeeded()
    }

    var panelHosts: [PanelHostView] {
        paneCanvas.panelHosts + [bottomDrawerPanel, rightDrawerPanel].compactMap { $0 }
    }

    private func beginDrawerSlide() {
        activeDrawerSlides += 1
        if activeDrawerSlides == 1 {
            for surface in allSurfaces { surface.setSizeSyncSuspended(true) }
        }
        SlideClip.apply(to: content)
    }

    private func endDrawerSlide() {
        activeDrawerSlides = max(0, activeDrawerSlides - 1)
        if activeDrawerSlides == 0 {
            SlideClip.remove(from: content)
            for surface in allSurfaces { surface.setSizeSyncSuspended(false) }
        }
    }

    private func runDrawerSlide(
        panel: PanelHostView, opening: Bool, parkOffset: CGVector,
        animate: [(constraint: NSLayoutConstraint, to: CGFloat)], isCurrent: @escaping () -> Bool
    ) {
        Motion.drawerSlide(
            panel: panel, opening: opening, parkOffset: parkOffset, animate: animate, in: content,
            beforeSlide: { [weak self] in self?.beginDrawerSlide() },
            completion: { [weak self] in
                guard let self else { return }
                let isLastSlide = self.activeDrawerSlides <= 1
                if isCurrent() {
                    if !opening { self.setAttached(panel, false) }
                    panel.layer?.transform = CATransform3DIdentity
                    if isLastSlide { self.relayoutPanels() }
                }
                self.endDrawerSlide()
            })
    }

    private func animateBottomDrawer(opening: Bool) {
        guard let bottomPanel = bottomDrawerPanel else {
            relayoutPanels()
            return
        }
        content.layoutSubtreeIfNeeded()
        let target = max(0, content.bounds.height * bottomDrawerRatio)
        let slide = target + ChromeMetrics.panelGap

        NSLayoutConstraint.deactivate(tileConstraints)
        setAttached(bottomPanel, true)
        let canvasBottomC = canvas.bottomAnchor.constraint(
            equalTo: content.bottomAnchor, constant: opening ? 0 : -slide)
        let drawerHeight = bottomPanel.heightAnchor.constraint(equalToConstant: target)
        drawerHeight.priority = .defaultHigh
        var cs: [NSLayoutConstraint] = [
            canvas.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            canvas.topAnchor.constraint(equalTo: content.topAnchor),
            canvasBottomC,
            bottomPanel.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            bottomPanel.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            drawerHeight,
        ]
        if isRightOpen, let rightPanel = rightDrawerPanel {
            let width = rightPanel.widthAnchor.constraint(
                equalTo: content.widthAnchor, multiplier: rightDrawerRatio)
            width.priority = .defaultHigh
            cs += [
                rightPanel.topAnchor.constraint(equalTo: content.topAnchor),
                rightPanel.bottomAnchor.constraint(equalTo: content.bottomAnchor),
                rightPanel.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                width,
                canvas.trailingAnchor.constraint(equalTo: rightPanel.leadingAnchor, constant: -ChromeMetrics.panelGap),
                bottomPanel.trailingAnchor.constraint(
                    equalTo: rightPanel.leadingAnchor, constant: -ChromeMetrics.panelGap),
            ]
        } else {
            cs += [
                canvas.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                bottomPanel.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            ]
        }
        NSLayoutConstraint.activate(cs)
        tileConstraints = cs
        content.layoutSubtreeIfNeeded()

        bottomDrawerAnimationID &+= 1
        let id = bottomDrawerAnimationID
        runDrawerSlide(
            panel: bottomPanel, opening: opening, parkOffset: CGVector(dx: 0, dy: -slide),
            animate: [(canvasBottomC, opening ? -slide : 0)],
            isCurrent: { [weak self] in self?.bottomDrawerAnimationID == id })
    }

    private func animateRightDrawer(opening: Bool) {
        guard let rightPanel = rightDrawerPanel else {
            relayoutPanels()
            return
        }
        content.layoutSubtreeIfNeeded()
        let target = max(0, content.bounds.width * rightDrawerRatio)
        let slide = target + ChromeMetrics.panelGap

        NSLayoutConstraint.deactivate(tileConstraints)
        setAttached(rightPanel, true)
        let canvasTrailingC = canvas.trailingAnchor.constraint(
            equalTo: content.trailingAnchor, constant: opening ? 0 : -slide)
        let drawerWidth = rightPanel.widthAnchor.constraint(equalToConstant: target)
        drawerWidth.priority = .defaultHigh
        var cs: [NSLayoutConstraint] = [
            canvas.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            canvas.topAnchor.constraint(equalTo: content.topAnchor),
            canvasTrailingC,
            rightPanel.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            rightPanel.topAnchor.constraint(equalTo: content.topAnchor),
            rightPanel.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            drawerWidth,
        ]
        var bottomTrailingC: NSLayoutConstraint?
        if isBottomOpen, let bottomPanel = bottomDrawerPanel {
            let height = bottomPanel.heightAnchor.constraint(
                equalTo: content.heightAnchor, multiplier: bottomDrawerRatio)
            height.priority = .defaultHigh
            let trailing = bottomPanel.trailingAnchor.constraint(
                equalTo: content.trailingAnchor, constant: opening ? 0 : -slide)
            bottomTrailingC = trailing
            cs += [
                bottomPanel.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                bottomPanel.bottomAnchor.constraint(equalTo: content.bottomAnchor),
                height,
                trailing,
                canvas.bottomAnchor.constraint(equalTo: bottomPanel.topAnchor, constant: -ChromeMetrics.panelGap),
            ]
        } else {
            cs.append(canvas.bottomAnchor.constraint(equalTo: content.bottomAnchor))
        }
        NSLayoutConstraint.activate(cs)
        tileConstraints = cs
        content.layoutSubtreeIfNeeded()

        rightDrawerAnimationID &+= 1
        let id = rightDrawerAnimationID
        var animate: [(constraint: NSLayoutConstraint, to: CGFloat)] = [(canvasTrailingC, opening ? -slide : 0)]
        if let bottomTrailingC { animate.append((bottomTrailingC, opening ? -slide : 0)) }
        runDrawerSlide(
            panel: rightPanel, opening: opening, parkOffset: CGVector(dx: slide, dy: 0),
            animate: animate, isCurrent: { [weak self] in self?.rightDrawerAnimationID == id })
    }

    private func relayoutPanels() {
        NSLayoutConstraint.deactivate(tileConstraints)
        tileConstraints = []

        let effectiveZoom = self.effectiveZoom

        let canvasVisible: Bool
        let bottomVisible: Bool
        let rightVisible: Bool
        if let z = effectiveZoom {
            canvasVisible = z == .pane
            bottomVisible = z == .bottomDrawer
            rightVisible = z == .rightDrawer
        } else {
            canvasVisible = true
            bottomVisible = isBottomOpen
            rightVisible = isRightOpen
        }
        setAttached(canvas, canvasVisible)
        if let p = bottomDrawerPanel { setAttached(p, bottomVisible) }
        if let p = rightDrawerPanel { setAttached(p, rightVisible) }
        syncPanelsShareScreen()

        if let z = effectiveZoom, let zv = zoomedView(z) {
            let cs = [
                zv.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                zv.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                zv.topAnchor.constraint(equalTo: content.topAnchor),
                zv.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            ]
            NSLayoutConstraint.activate(cs)
            tileConstraints = cs
            return
        }

        var cs: [NSLayoutConstraint] = [
            canvas.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            canvas.topAnchor.constraint(equalTo: content.topAnchor),
        ]

        if isRightOpen, let rightPanel = rightDrawerPanel {
            let width = rightPanel.widthAnchor.constraint(
                equalTo: content.widthAnchor, multiplier: rightDrawerRatio)
            width.priority = .defaultHigh
            cs += [
                rightPanel.topAnchor.constraint(equalTo: content.topAnchor),
                rightPanel.bottomAnchor.constraint(equalTo: content.bottomAnchor),
                rightPanel.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                width,
                canvas.trailingAnchor.constraint(equalTo: rightPanel.leadingAnchor, constant: -ChromeMetrics.panelGap),
            ]
        } else {
            cs.append(canvas.trailingAnchor.constraint(equalTo: content.trailingAnchor))
        }

        if isBottomOpen, let bottomPanel = bottomDrawerPanel {
            let height = bottomPanel.heightAnchor.constraint(
                equalTo: content.heightAnchor, multiplier: bottomDrawerRatio)
            height.priority = .defaultHigh
            cs += [
                bottomPanel.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                bottomPanel.bottomAnchor.constraint(equalTo: content.bottomAnchor),
                height,
                canvas.bottomAnchor.constraint(equalTo: bottomPanel.topAnchor, constant: -ChromeMetrics.panelGap),
            ]
            if isRightOpen, let rightPanel = rightDrawerPanel {
                cs.append(
                    bottomPanel.trailingAnchor.constraint(
                        equalTo: rightPanel.leadingAnchor, constant: -ChromeMetrics.panelGap))
            } else {
                cs.append(bottomPanel.trailingAnchor.constraint(equalTo: content.trailingAnchor))
            }
        } else {
            cs.append(canvas.bottomAnchor.constraint(equalTo: content.bottomAnchor))
        }

        NSLayoutConstraint.activate(cs)
        tileConstraints = cs
    }
}

extension TabController: TerminalSurfaceDelegate {
    // Pane events already arrive through `PaneCanvasController`; forwarding them too would double them.
    private func relay(_ s: TerminalSurface, _ event: SurfaceEvent) {
        guard s === bottomDrawerSurface || s === rightDrawerSurface else { return }
        onSurfaceEvent?(s, event)
    }
    func surface(_ s: TerminalSurface, wantsToOpenRemoteFile link: RemoteFileLink) {
        relay(s, .openRemoteFile(link))
    }
    func surface(_ s: TerminalSurface, heldLink link: HeldLink) {
        relay(s, .heldLink(link))
    }
    func surface(_ s: TerminalSurface, scrollPositionDidChange position: TerminalScrollPosition) {
        relay(s, .scrollPosition(position))
    }
    func surfaceSelectionDidChange(_ s: TerminalSurface) {
        relay(s, .selectionChanged)
    }
    func surface(_ s: TerminalSurface, searchTotalDidChange total: Int?) {
        relay(s, .search(.total(total)))
    }
    func surface(_ s: TerminalSurface, searchSelectionDidChange index: Int?, start: TerminalGridMark?) {
        relay(s, .search(.selected(index, start: start)))
    }
    func surfaceDidEndSearch(_ s: TerminalSurface) {
        relay(s, .search(.ended))
    }
    func surface(_ s: TerminalSurface, wantsSearchWithNeedle needle: String) {
        relay(s, .search(.wanted(needle: needle)))
    }
    func surfaceWantsFocus(_ s: TerminalSurface) {
        if s === bottomDrawerSurface { focusDrawer(.bottom) } else if s === rightDrawerSurface { focusDrawer(.right) }
    }
    func surface(_ s: TerminalSurface, didPostNotification n: TerminalNotification) {
        guard let id = drawerSurfaceID(of: s) else { return }
        onNotification?(id, n)
    }
    func surface(_ s: TerminalSurface, commandDidFinish result: TerminalCommandResult) {
        guard let id = drawerSurfaceID(of: s) else { return }
        onCommandFinished?(id, result)
    }
    func surface(_ s: TerminalSurface, progressDidChange p: TerminalProgress?) {
        guard let id = drawerSurfaceID(of: s) else { return }
        onProgress?(id, p)
    }
    func surface(_ s: TerminalSurface, programStatusDidChange status: TerminalProgramStatus?) {
        guard let id = drawerSurfaceID(of: s) else { return }
        onProgramStatus?(id, status)
    }
    func surface(_ s: TerminalSurface, titleDidChange title: String) {
        guard let id = drawerSurfaceID(of: s) else { return }
        onTitle?(id, title)
    }

    func surface(_ s: TerminalSurface, cwdDidChange url: URL) {
        guard let id = drawerSurfaceID(of: s) else { return }
        if s === bottomDrawerSurface { refreshDrawerHeader(bottomDrawerPanel, s, id) }
        if s === rightDrawerSurface { refreshDrawerHeader(rightDrawerPanel, s, id) }
        onLayoutChanged?()
    }

    private func drawerSurfaceID(of s: TerminalSurface) -> SurfaceID? {
        if s === bottomDrawerSurface { return bottomDrawerSurfaceID }
        if s === rightDrawerSurface { return rightDrawerSurfaceID }
        return nil
    }
    func surface(_ s: TerminalSurface, linkStateDidChange state: TerminalLinkState) {
        if s === bottomDrawerSurface {
            bottomDrawerPanel?.header?.linkState = state
        } else if s === rightDrawerSurface {
            rightDrawerPanel?.header?.linkState = state
        }
    }
    func surface(_ s: TerminalSurface, sizeOwnerDidChange owner: TerminalSizeOwner?) {
        if s === bottomDrawerSurface {
            bottomDrawerPanel?.header?.sizeOwner = owner
        } else if s === rightDrawerSurface {
            rightDrawerPanel?.header?.sizeOwner = owner
        }
    }
    func surface(_ s: TerminalSurface, backgroundDidChange color: TerminalColor) {
        if s === bottomDrawerSurface {
            bottomDrawerPanel?.backgroundOverride = color
        } else if s === rightDrawerSurface {
            rightDrawerPanel?.backgroundOverride = color
        }
    }
    func surface(_ s: TerminalSurface, hoveredLinkDidChange url: String?) {
        if s === bottomDrawerSurface, let panel = bottomDrawerPanel {
            LinkPreviewPresenter.shared.update(url, near: panel)
        } else if s === rightDrawerSurface, let panel = rightDrawerPanel {
            LinkPreviewPresenter.shared.update(url, near: panel)
        }
    }
    func surfaceDidExit(_ s: TerminalSurface, code: Int32?) {
        guard s === bottomDrawerSurface || s === rightDrawerSurface else { return }
        onSurfaceExited?(s)
        if s === bottomDrawerSurface {
            closeDrawer(.bottom, by: .agent)
        } else if s === rightDrawerSurface {
            closeDrawer(.right, by: .agent)
        }
    }

    private func closeDrawer(_ edge: DrawerEdge, by closer: TerminalCloser) {
        let ref: PanelRef
        switch edge {
        case .bottom:
            ref = .bottomDrawer
            if zoomedPanel == .bottomDrawer { zoomedPanel = nil }
            bottomDrawerPanel?.removeFromSuperview()
            bottomDrawerSurface?.terminate(by: closer)
            bottomDrawerSurface = nil
            bottomDrawerPanel = nil
            unregisterDrawerToken(.bottomDrawer)
            isBottomOpen = false
        case .right:
            ref = .rightDrawer
            if zoomedPanel == .rightDrawer { zoomedPanel = nil }
            rightDrawerPanel?.removeFromSuperview()
            rightDrawerSurface?.terminate(by: closer)
            rightDrawerSurface = nil
            rightDrawerPanel = nil
            unregisterDrawerToken(.rightDrawer)
            isRightOpen = false
        }
        relayoutPanels()
        if focusedPanel == ref {
            if isToolFloatOpen() { focusedPanel = .pane } else { paneCanvas.focusActivePane() }
        }
    }

    func surfaceDidFailToStart(_ s: TerminalSurface) {
        let descriptor: String
        if s === bottomDrawerSurface {
            descriptor = "The bottom drawer"
        } else if s === rightDrawerSurface {
            descriptor = "The right drawer"
        } else {
            return
        }
        warnSurfaceFailed(descriptor: descriptor)
        surfaceDidExit(s, code: nil)
    }

    private func warnSurfaceFailed(descriptor: String) {
        onRequestToast?(Self.surfaceFailedToast(descriptor: descriptor))
    }

    static func surfaceFailedToast(descriptor: String) -> ToastContent {
        ToastContent(
            variant: .warning, title: "Terminal Didn't Start",
            message: "\(descriptor) failed to launch. Open it again to retry.")
    }
}
