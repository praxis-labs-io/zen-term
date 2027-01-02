import AppKit
import AppLog
import ControlProtocol
import LayoutKit
import PageKit
import PaneKit
import TerminalKit
import WorktreeKit

import struct ZenTermCore.AgentFacts
import struct ZenTermCore.GeneralConfig
import enum ZenTermCore.KeyAction
import struct ZenTermCore.Rgb
import func ZenTermCore.tabName

nonisolated enum DrawerEdge: CaseIterable {
    case bottom, right

    init(_ drawer: ListResult.Drawer) {
        switch drawer {
        case .bottom: self = .bottom
        case .right: self = .right
        }
    }

    var symbol: String {
        switch self {
        case .bottom: return "rectangle.bottomthird.inset.filled"
        case .right: return "rectangle.trailingthird.inset.filled"
        }
    }

    var toggleChord: KeyAction {
        switch self {
        case .bottom: return .command(.toggleBottomDrawer)
        case .right: return .command(.toggleRightDrawer)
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
    var bottomHoldsPage = false
    var rightHoldsPage = false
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
    private static var maxDrawerFraction: CGFloat { GeneralConfig.current.maxDrawerFraction }

    private var drawers: [DrawerEdge: Drawer] = [:]
    private var openDrawers: Set<DrawerEdge> = []
    private var isBottomOpen: Bool { openDrawers.contains(.bottom) }
    private var isRightOpen: Bool { openDrawers.contains(.right) }
    private var bottomDrawerPanel: PanelHostView? { drawers[.bottom]?.panel }
    private var rightDrawerPanel: PanelHostView? { drawers[.right]?.panel }
    private var drawerSurfaces: [TerminalSurface] { DrawerEdge.allCases.compactMap { drawers[$0]?.surface } }

    // A pane that moves in keeps its wait, so it is `seen` only once a person looks.
    private func setDrawer(_ edge: DrawerEdge, open: Bool, seen: Bool = true) {
        if open { openDrawers.insert(edge) } else { openDrawers.remove(edge) }
        onOverlayStateChanged?()
        onLayoutChanged?()
        if open, seen, let id = drawers[edge]?.surfaceID { onSurfaceShown?(id) }
    }

    // A tool float, card or confirm over the tab holds the keyboard.
    private let isCovered: () -> Bool

    private enum PanelRef: Equatable {
        case pane
        case drawer(DrawerEdge)
        var asZoomed: ZoomedPanel {
            switch self {
            case .pane: return .pane
            case .drawer(.bottom): return .bottomDrawer
            case .drawer(.right): return .rightDrawer
            }
        }
    }
    private var focusedPanel: PanelRef = .pane

    private var zoomedPanel: PanelRef? { didSet { onOverlayStateChanged?() } }
    var isZoomed: Bool { zoomedPanel != nil }

    private var focusedDrawer: Drawer? {
        guard case .drawer(let edge) = focusedPanel else { return nil }
        return drawers[edge]
    }

    var onSurfaceEvent: ((TerminalSurface, SurfaceEvent) -> Void)?

    var focusedScrollTarget: (surface: TerminalSurface, panel: PanelHostView)? {
        guard isDrawerFocused else { return paneCanvas.focusedScrollTarget }
        return focusedDrawer.flatMap { drawer in drawer.surface.map { ($0, drawer.panel) } }
    }

    private var tileConstraints: [NSLayoutConstraint] = []
    private var drawerDividers: [DrawerEdge: SplitDivider] = [:]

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

    var onHeaderControl: ((KeyAction) -> Void)? {
        didSet { paneCanvas.onHeaderControl = onHeaderControl }
    }
    var movesToFloat: ((Int) -> Bool)? {
        didSet { paneCanvas.movesToFloat = movesToFloat }
    }

    var running: (SurfaceID, TerminalSurface) -> RunningProgram = { RunningProgram(in: $1) } {
        didSet { paneCanvas.running = running }
    }

    var reportedAgent: (SurfaceID) -> AgentFacts? {
        get { paneCanvas.reportedAgent }
        set { paneCanvas.reportedAgent = newValue }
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
    var title: String { tabName(given: pinnedTitle, live: liveTitle) }
    var liveTitle: String { paneCanvas.title }
    // The folder the tab's name reads, which a focused drawer or page does not change: a page's folder only resolves its addresses.
    var paneFolder: URL? { paneCanvas.focusesPage ? nil : paneCanvas.focusedCWD }
    // Falls back to the pane, because nil reads downstream as "no repository".
    var focusedCWD: URL? { focusedDrawer?.surface?.currentDirectory ?? paneCanvas.focusedCWD }

    var removedWorktree: () -> WorktreeOrigin? {
        get { paneCanvas.removedWorktree }
        set { paneCanvas.removedWorktree = newValue }
    }

    var refusesSplit: () -> Bool {
        get { paneCanvas.refusesSplit }
        set { paneCanvas.refusesSplit = newValue }
    }

    var sessionCWD: URL? { removedWorktree()?.relocating(focusedCWD) ?? focusedCWD }

    // Not `focusedCWD`: removing a worktree matches the folder the tab was opened for.
    let openedCWD: URL?

    var isSinglePane: Bool { paneCanvas.paneCount == 1 }

    var allSurfaces: [TerminalSurface] {
        paneCanvas.allSurfaces + drawerSurfaces + paneFloats.surfaces
    }

    var focusedPaneIsBusy: Bool { paneCanvas.focusedPaneIsBusy }
    // `paneCanvas.focusedLeaf` stays on the last pane while a drawer holds focus, so ask the focused panel.
    var focusedPaneIsVim: Bool {
        guard isDrawerFocused else { return paneCanvas.focusedPaneIsVim }
        return focusedDrawer.map { NavRegistry.shared.isVim(token: $0.token) } ?? false
    }

    var hasBusyDrawer: Bool { drawers.values.contains(where: \.isBusy) }

    var hiddenRunningDrawers: [DrawerEdge] {
        DrawerEdge.allCases.filter { drawers[$0]?.isBusy == true && !openDrawers.contains($0) }
    }

    var isDrawerFocused: Bool { focusedPanel != .pane }

    var focusesPage: Bool { paneCanvas.focusesPage }

    var focusedPageHeader: PaneHeader? {
        if let header = pageFloats.topmostHeader { return header }
        guard isDrawerFocused else { return paneCanvas.focusedPageHeader }
        return focusedDrawer.flatMap { $0.page == nil ? nil : $0.panel.header }
    }

    var tabChip: ProcessIcon? {
        if let chip = paneCanvas.focusedPageChip { return chip }
        guard let id = paneCanvas.focusedSurfaceID, let surface = paneCanvas.surface(id) else { return nil }
        return running(id, surface).process
    }

    var focusedSurfaceID: SurfaceID? {
        isDrawerFocused ? focusedDrawer?.surfaceID : paneCanvas.focusedSurfaceID
    }

    func isOnScreen(_ surface: SurfaceID) -> Bool {
        drawerEdge(of: surface).map(openDrawers.contains) ?? paneCanvas.liveSurfaceIDs.contains(surface)
    }

    var drawerSurfaceIDs: (bottom: SurfaceID?, right: SurfaceID?) {
        (drawers[.bottom]?.surfaceID, drawers[.right]?.surfaceID)
    }

    var surfaceIDs: [SurfaceID] {
        paneCanvas.liveSurfaceIDs + DrawerEdge.allCases.compactMap { drawers[$0]?.surfaceID } + paneFloats.surfaceIDs
    }

    private var drawerHandles: [PaneHandle] { DrawerEdge.allCases.compactMap(drawerHandle) }

    var paneHandles: [PaneHandle] {
        paneCanvas.paneHandles + drawerHandles.filter { $0.surface != nil } + paneFloats.handles
    }

    func isFloatPane(_ surface: SurfaceID) -> Bool { paneFloats.contains(surface: surface) }

    func drawerHandle(_ edge: DrawerEdge) -> PaneHandle? { drawers[edge]?.handle(at: edge) }

    private func drawerEdge(of id: SurfaceID) -> DrawerEdge? {
        DrawerEdge.allCases.first { drawers[$0]?.surfaceID == id }
    }

    func drawerEdge(token: Int) -> DrawerEdge? {
        DrawerEdge.allCases.first { drawers[$0]?.token == token }
    }

    private func drawerEdge(showing surface: TerminalSurface) -> DrawerEdge? {
        DrawerEdge.allCases.first { drawers[$0]?.surface === surface }
    }

    private func drawerEdge(showing page: PageSurface) -> DrawerEdge? {
        DrawerEdge.allCases.first { drawers[$0]?.page === page }
    }

    func surface(_ id: SurfaceID) -> TerminalSurface? {
        if let edge = drawerEdge(of: id) { return drawers[edge]?.surface }
        return paneFloats.surface(id) ?? paneCanvas.surface(id)
    }

    func focus(surface id: SurfaceID) {
        guard !paneFloats.contains(surface: id) else { return }
        guard id != focusedSurfaceID else { return restoreUnifiedFocus() }
        if let edge = drawerEdge(of: id) { return reveal(edge) }
        exitZoomIfNeeded()
        paneCanvas.focus(surface: id)
    }

    private func reveal(_ edge: DrawerEdge) {
        if zoomedPanel == .drawer(edge) { return focusDrawer(edge) }
        exitZoomIfNeeded()
        if !openDrawers.contains(edge) { toggleDrawer(edge) }
        focusDrawer(edge)
    }

    var focusedDrawerHandle: PaneHandle? {
        guard case .drawer(let edge) = focusedPanel else { return nil }
        return drawers[edge]?.handle(at: edge)
    }

    var overlayState: OverlayState {
        OverlayState(
            isBottomOpen: isBottomOpen, isRightOpen: isRightOpen,
            zoomed: zoomedPanel.map(\.asZoomed),
            bottomBusy: drawers[.bottom]?.isBusy == true,
            rightBusy: drawers[.right]?.isBusy == true,
            bottomHoldsPage: drawers[.bottom]?.page != nil,
            rightHoldsPage: drawers[.right]?.page != nil)
    }
    var onOverlayStateChanged: (() -> Void)?

    var onRequestToast: ((ToastContent) -> Void)?
    var openPagesElsewhere: (() -> [PageAddressList.OpenPage])?
    var onFocusOpenPage: ((Int) -> Void)?
    var onOpenRecentPage: ((RecentPage) -> Void)?
    var onOpenLinkInNewTab: ((URL) -> Void)?
    var onConfirmPageDownload: ((ConfirmPrompt, @escaping (Bool) -> Void) -> Void)? {
        didSet { paneCanvas.onConfirmPageDownload = onConfirmPageDownload }
    }
    var onPageMessage: ((PageSurface, String) async -> String?)? {
        didSet { paneCanvas.onPageMessage = onPageMessage }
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
        backingScale: CGFloat? = nil, initialPage: PageLaunch? = nil, arriving: PaneInTransit? = nil,
        transit: LayoutTransit? = nil, isCovered: @escaping () -> Bool = { false },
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
        self.isCovered = isCovered
        self.makeSurface = makeSurface
        paneCanvas = PaneCanvasController(
            initialCWD: initialCWD, initialCommand: initialCommand, env: env, restoring: layout,
            focusedPane: focusedPane, mainPane: initialPage == nil && arriving == nil ? mainPane : nil,
            backingScale: backingScale, initialPage: initialPage, arriving: arriving, transit: transit,
            isCovered: isCovered,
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
        paneCanvas.onHeaderDrag = { [weak self] token, phase, point in self?.onPaneDrag(token, phase, point) }
        paneCanvas.openPagesElsewhere = { [weak self] in self?.openPagesElsewhere?() ?? [] }
        paneCanvas.onFocusOpenPage = { [weak self] in self?.onFocusOpenPage?($0) }
        paneCanvas.onOpenRecentPage = { [weak self] in self?.onOpenRecentPage?($0) }
        paneCanvas.onOpenLinkInNewTab = { [weak self] in self?.onOpenLinkInNewTab?($0) }
        wireFloats()
    }

    private func wireFloats() {
        paneFloats.onNotification = { [weak self] id, n in self?.onNotification?(id, n) }
        paneFloats.onCommandFinished = { [weak self] id, result in self?.onCommandFinished?(id, result) }
        paneFloats.onProgress = { [weak self] id, p in self?.onProgress?(id, p) }
        paneFloats.onProgramStatus = { [weak self] id, status in self?.onProgramStatus?(id, status) }
        paneFloats.onTitle = { [weak self] id, title in self?.onTitle?(id, title) }
        paneFloats.onRecordLoaded = { [weak self] surface, id, record, changedLayout in
            self?.onSurfaceEvent?(surface, .recordLoaded(id, record))
            if changedLayout { self?.onLayoutChanged?() }
        }
        paneFloats.onLabelsChanged = { [weak self] surface, id, labels in
            self?.onSurfaceEvent?(surface, .labelsChanged(id, labels))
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

    // `transit` holds the live panes this tab takes from elsewhere, or from its own floats.
    func apply(
        _ tab: LayoutDocument.Tab, floatArea: NSSize, transit: LayoutTransit? = nil,
        address: (TerminalSurface) -> String?, detach: ([TerminalSurface]) -> Void,
        reattaching: (LayoutDocument.Terminal) -> LayoutDocument.Terminal,
        adopting: (LayoutDocument.Terminal) -> LayoutDocument.Terminal
    ) {
        pinnedTitle = tab.name
        let attached = Set(paneCanvas.allSurfaces.compactMap(address))
        let panes = tab.panes.mapTerminals { terminal in
            terminal.terminal.map(attached.contains) == true ? terminal : reattaching(terminal)
        }
        paneCanvas.apply(panes, transit: transit, address: address, detach: detach)
        if let recipe = tab.recipe { paneCanvas.mainPaneIndex = recipe.mainPane }
        let stored: [(DrawerEdge, LayoutDocument.Terminal?)] = [
            (.bottom, tab.drawers.bottom), (.right, tab.drawers.right),
        ]
        var replacedWhileOpen: Set<DrawerEdge> = []
        var arrived: Set<DrawerEdge> = []
        for (edge, stored) in stored {
            if let pane = stored.flatMap({ transit?.take($0) }) {
                if let drawer = drawers[edge] {
                    drawer.surface.map { detach([$0]) }
                    closeDrawer(edge, by: .agent)
                }
                put(pane, in: edge, revealing: true)
                arrived.insert(edge)
            }
            if arrived.contains(edge) || keepsDrawer(edge, for: stored, address: address) {
                followDrawerPage(edge, stored)
                continue
            }
            if openDrawers.contains(edge), drawers[edge]?.page != nil || stored?.page == nil {
                replacedWhileOpen.insert(edge)
            }
            drawers[edge]?.surface.map { detach([$0]) }
            closeDrawer(edge, by: .agent)
        }
        var shown = Set(allSurfaces.compactMap(address))
        func unshown(_ terminal: LayoutDocument.Terminal?) -> LayoutDocument.Terminal? {
            guard let terminal, let at = terminal.terminal, shown.insert(at).inserted else { return nil }
            return terminal
        }
        for (edge, stored) in stored where drawers[edge] == nil {
            let isOpen = replacedWhileOpen.contains(edge)
            if stored?.page != nil {
                restoreDrawer(edge, stored, open: isOpen)
            } else if let terminal = unshown(stored) {
                restoreDrawer(edge, adopting(terminal), open: isOpen)
            }
            if isOpen { relayoutPanels() }
        }
        for float in tab.floats {
            guard let pane = unshown(float.pane) else { continue }
            let stored = transit?.holds(pane) == true ? pane : adopting(pane)
            restoreFloats([LayoutDocument.Float(pane: stored)], in: floatArea, transit: transit)
        }
    }

    func dockRefusal(float token: Int) -> FloatDock.Refusal? {
        guard paneFloats.contains(token: token) else { return .closed }
        switch arrivalRefusal {
        case .focusMode: return .focusMode
        case .none: return nil
        default: return .noRoom
        }
    }

    // The float's live surface joins the end of the root run, so its token and its `SurfaceID` stay.
    func dock(float token: Int, beforeRelease: () -> Void = {}) -> FloatDock.Refusal? {
        if let refusal = dockRefusal(float: token) { return refusal }
        beforeRelease()
        guard var pane = paneFloats.release(token: token) else { return .closed }
        let record = pane.record
        pane.record.outlivesParent = true
        guard paneCanvas.receive(pane) else {
            pane.record = record
            paneFloats.receive(pane)
            return .noRoom
        }
        return nil
    }

    // A shell's own exit closes its drawer, so another writer's document ends one only to put another pane there. A page
    // has no terminal to end, so it goes when that document drops its token.
    private func keepsDrawer(
        _ edge: DrawerEdge, for stored: LayoutDocument.Terminal?, address: (TerminalSurface) -> String?
    ) -> Bool {
        guard let drawer = drawers[edge] else { return true }
        guard let page = drawer.page else {
            guard stored?.page == nil else { return false }
            guard let shown = drawer.surface.flatMap(address), let named = stored?.terminal else { return true }
            return shown == named
        }
        return drawer.token == stored?.page?.token && page.agentID == stored?.page?.agentID
    }

    private func followDrawerPage(_ edge: DrawerEdge, _ stored: LayoutDocument.Terminal?) {
        guard let stored, let navigated = stored.page, let page = drawers[edge]?.page, page.follow(navigated) else {
            return
        }
        takeDrawerPage(
            edge, record: stored.pageRecord(replacing: drawers[edge]?.record),
            folder: stored.cwd.map { URL(fileURLWithPath: $0) })
    }

    private func takeDrawerPage(_ edge: DrawerEdge, record: PaneRecord, folder: URL?) {
        if drawers[edge]?.record.hasSameParent(as: record) == false { drawers[edge]?.page?.messages.endPending() }
        drawers[edge]?.pageFolder = folder
        drawers[edge]?.record = record
    }

    func restoreFloats(_ floats: [LayoutDocument.Float], in area: NSSize, transit: LayoutTransit? = nil) {
        for float in floats {
            if let arrived = transit?.take(float.pane) {
                paneFloats.receive(arrived.moved(toFloat: true))
                continue
            }
            let token = openFloatPane(
                running: nil, cwd: float.pane.cwd.map { URL(fileURLWithPath: $0) }, in: area,
                restoring: float.pane.pane, terminal: float.pane.terminal)
            guard let record = float.pane.record else { continue }
            updateRecord(pane: token) { record.apply(to: &$0) }
        }
    }

    func layout(address: (TerminalSurface) -> String?) -> LayoutDocument.Tab {
        LayoutDocument.Tab(
            key: key, name: pinnedTitle, panes: paneCanvas.layout(address: address),
            drawers: LayoutDocument.Drawers(
                bottom: drawers[.bottom]?.layout(address: address), right: drawers[.right]?.layout(address: address)),
            floats: paneFloats.handles.map {
                LayoutDocument.Float(
                    pane: LayoutDocument.Terminal(
                        cwd: $0.cwd?.path, terminal: $0.surface.flatMap(address), record: $0.record))
            },
            recipe: recipeTab.map { LayoutDocument.Recipe(tab: $0, mainPane: paneCanvas.mainPaneIndex) })
    }
    func split(_ axis: SplitAxis?) {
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

    // A person's change, so the keyboard stays with the pane. A drawer outside the layout leaves only Equalize All.
    func rearrange(_ change: PaneRearrangement) {
        if isZoomed { return toastZoomBlocked(change.verb) }
        if isDrawerFocused, change != .equalizeAll { return toastRearrangeRefused(.drawer, change) }
        switch paneCanvas.rearrange(change, focusing: !isDrawerFocused) {
        case nil: Log.info("panes rearranged (\(KeyAction.command(change.command).token()))", category: .panes)
        case .nothingToChange?: NSSound.beep()
        case let refusal?: toastRearrangeRefused(refusal, change)
        }
    }

    // A drag of one of this tab's headers. A window takes it over, since the drag can leave the tab.
    lazy var onPaneDrag: (Int?, DragHandle.Phase, NSPoint) -> Void = { [weak self] in self?.dragPane($0, $1, at: $2) }

    func dragPane(_ token: Int?, _ phase: DragHandle.Phase, at point: NSPoint) {
        switch phase {
        case .began:
            guard let token else { return }
            if isZoomed { return toastZoomBlocked("move a pane") }
            paneDrag = PaneDrag(
                over: content, dimming: { [weak self] in self?.frame(ofDragged: token, in: $0) },
                answer: { [weak self] point, view in self?.dropAnswer(for: token, at: point, in: view) },
                drop: { [weak self] target in self?.drop(token, on: target) })
        case .moved:
            paneDrag?.move(to: point)
        case .ended:
            paneDrag?.end(at: point)
            paneDrag = nil
        case .cancelled:
            paneDrag?.cancel()
            paneDrag = nil
        }
    }

    private func panelFrames(in view: NSView, open: Set<DrawerEdge>) -> TabPanelFrames {
        TabPanelFrames(
            in: view.bounds.size, open: open, bottomRatio: bottomDrawerRatio, rightRatio: rightDrawerRatio,
            gap: ChromeMetrics.panelGap)
    }

    // An open drawer takes a drop anywhere on it. A closed one takes it in the outermost band of its edge, and the
    // layout's own edge is the band inside that.
    private func dropAnswer(for token: Int, at point: CGPoint, in view: NSView) -> PaneDrag.Answer? {
        guard view.bounds.contains(point) else { return nil }
        let source = drawerEdge(token: token)
        let reach = PaneCanvasController.dropReach
        for edge in DrawerEdge.allCases where openDrawers.contains(edge) {
            guard let panel = drawers[edge]?.panel, PaneGeometry.flipped(panel, in: view).contains(point)
            else { continue }
            return edge == source ? nil : drawerAnswer(edge, in: view)
        }
        let closed = DrawerEdge.allCases.filter { !openDrawers.contains($0) }
        let bands = closed.map { ($0, $0 == .bottom ? view.bounds.maxY - point.y : view.bounds.maxX - point.x) }
        if let (edge, distance) = bands.min(by: { $0.1 < $1.1 }), distance < reach {
            return drawerAnswer(edge, in: view)
        }
        let drawn = PaneGeometry.flipped(canvas, in: view)
        var area = drawn
        if closed.contains(.bottom) { area.size.height -= reach }
        if closed.contains(.right) { area.size.width -= reach }
        let room = source.map { panelFrames(in: view, open: openDrawers.subtracting([$0])).canvas } ?? drawn
        guard
            let (slot, drop) = paneCanvas.drop(
                of: token, at: point, in: view, within: area, landingIn: room, holdsPlace: source != nil),
            let mark = paneCanvas.dropAreas(in: view, layout: drawn).mark(
                of: slot, drop,
                swapLabel: { [paneCanvas] in Self.swapLabel(naming: paneCanvas.headerContent(of: $0)) })
        else { return nil }
        return PaneDrag.Answer(target: .slot(slot), shows: mark)
    }

    private func drawerAnswer(_ edge: DrawerEdge, in view: NSView) -> PaneDrag.Answer {
        let drop = DrawerDrop(edge: edge, swaps: drawers[edge] != nil)
        return PaneDrag.Answer(target: .drawer(edge), shows: drop.mark(in: view.bounds))
    }

    private func frame(ofDragged token: Int, in view: NSView) -> CGRect? {
        guard let edge = drawerEdge(token: token) else { return paneCanvas.frame(of: token, in: view) }
        return openDrawers.contains(edge) ? drawers[edge].map { PaneGeometry.flipped($0.panel, in: view) } : nil
    }

    func carried(pane token: Int) -> DragTooltip? {
        let edge = drawerEdge(token: token)
        let content = edge.flatMap { drawers[$0]?.panel.header?.content } ?? paneCanvas.headerContent(token: token)
        return content.map {
            let title = Self.name(of: $0) ?? "Pane"
            return DragTooltip(process: $0.process, title: title, detail: DragTooltip.detail(of: $0, after: title))
        }
    }

    func token(tradingPlacesAt slot: PaneSlot) -> Int? { paneCanvas.token(tradingPlacesAt: slot) }

    static func swapLabel(naming content: PaneHeader.Content?) -> String {
        "Swaps With \(content.flatMap { name(of: $0) } ?? "Pane")"
    }

    private static func name(of content: PaneHeader.Content) -> String? {
        [content.name, content.address?.name].compactMap { $0 }.first { !$0.isEmpty }
    }

    // The window performs a drop, as it does a command, so the offline gate and the refusals are one.
    private func drop(_ token: Int, on target: PaneDrag.Target) {
        switch target {
        case .slot(let slot):
            onPaneDrop?(token, slot)
        case .drawer(let edge):
            onDrawerDrop?(token, edge)
        }
    }

    var onPaneDrop: ((Int, PaneSlot) -> Void)?
    var onDrawerDrop: ((Int, DrawerEdge) -> Void)?

    func holdsInDrawer(pane token: Int) -> Bool { drawerEdge(token: token) != nil }

    @discardableResult
    func place(pane token: Int, at slot: PaneSlot, focusing: Bool) -> PaneRearrangeRefusal? {
        let refusal = paneCanvas.place(token: token, at: slot, focusing: focusing)
        if refusal == nil { Log.info("pane moved to a slot", category: .panes) }
        return refusal
    }

    func slot(beside token: Int, _ side: Direction) -> PaneSlot? { paneCanvas.slot(beside: token, side) }

    func slot(swapping token: Int) -> PaneSlot? { paneCanvas.slot(swapping: token) }

    func slot(between first: Int, and second: Int, for moving: Int) -> PaneSlot? {
        paneCanvas.slot(between: first, and: second, for: moving)
    }

    func rearrange(_ change: PaneRearrangement, pane token: Int) -> PaneRearrangeRefusal? {
        switch location(ofPane: token) {
        case .drawer?: return .drawer
        case .float?, .scratch?: return .float
        case .tree?, nil: break
        }
        return isZoomed ? .focusMode : paneCanvas.rearrange(change, token: token)
    }

    func floats(following token: Int) -> [Int] {
        var following: [Int] = []
        var parents: Set<Int> = [token]
        while true {
            let next = paneFloats.handles.filter {
                $0.record.parent.map(parents.contains) == true && !following.contains($0.token)
            }
            guard !next.isEmpty else { return following }
            following += next.map(\.token)
            parents.formUnion(next.map(\.token))
        }
    }

    var focusedPaneToken: Int? { isDrawerFocused ? focusedDrawer?.token : paneCanvas.focusedPaneToken }

    var arrivalRefusal: PaneRearrangeRefusal? { arrivalRefusal(at: .rootEnd) }

    func arrivalRefusal(at slot: PaneSlot) -> PaneRearrangeRefusal? {
        if isZoomed { return .focusMode }
        return paneCanvas.hasRoomForArrival(at: slot) ? nil : .tooSmall
    }

    // A pane and the floats that follow it.
    typealias Moved = (pane: PaneInTransit, floats: [PaneInTransit])

    func release(pane token: Int) -> Moved? {
        guard paneCanvas.contains(token: token) || drawerEdge(token: token) != nil else { return nil }
        exitZoomIfNeeded(animated: false)
        let following = floats(following: token)
        guard let pane = releaseTiledOrDrawer(token) else { return nil }
        return (pane, following.compactMap(paneFloats.release))
    }

    func releaseLastPane(_ token: Int) -> Moved? {
        exitZoomIfNeeded(animated: false)
        let following = floats(following: token)
        guard let pane = paneCanvas.release(token: token, startingShellIn: sessionCWD) else { return nil }
        return (pane, following.compactMap(paneFloats.release))
    }

    // The float panes that follow a pane this tab does not hold, as Scratch's.
    func releaseFloats(following token: Int) -> [PaneInTransit] {
        floats(following: token).compactMap(paneFloats.release)
    }

    // One tiled, drawer or float pane, without the floats that follow it in a move by hand.
    func release(only token: Int) -> PaneInTransit? {
        paneFloats.release(token: token) ?? releaseTiledOrDrawer(token)
    }

    private func releaseTiledOrDrawer(_ token: Int) -> PaneInTransit? {
        guard let edge = drawerEdge(token: token) else { return paneCanvas.release(token: token) }
        let pane = lift(edge)
        settleEmptied(edge)
        return pane
    }

    // The drawer keeps its place on screen for the pane the caller puts there next.
    func releaseOccupant(of edge: DrawerEdge) -> Moved? {
        guard let token = drawers[edge]?.token else { return nil }
        exitZoomIfNeeded(animated: false)
        let following = floats(following: token)
        return lift(edge).map { ($0, following.compactMap(paneFloats.release)) }
    }

    // What leaves gives its exact place to `arriving`: a leaf of the tree, or a drawer as shown or hidden as it was.
    func exchange(pane token: Int, for arriving: Moved) -> Moved? {
        exitZoomIfNeeded(animated: false)
        let following = floats(following: token)
        let left: PaneInTransit?
        if let edge = drawerEdge(token: token) {
            left = lift(edge)
            put(arriving.pane, in: edge, revealing: false)
        } else {
            left = paneCanvas.exchange(token: token, for: arriving.pane)
        }
        guard let left else { return nil }
        let floats = following.compactMap(paneFloats.release)
        receive(floats: arriving.floats)
        return (left, floats)
    }

    func receive(_ moved: Moved, in edge: DrawerEdge, transferring: Bool = false) {
        exitZoomIfNeeded(animated: false)
        put(moved.pane, in: edge, revealing: true, transferring: transferring)
        receive(floats: moved.floats)
    }

    func moveToLayout(drawerPane token: Int, at slot: PaneSlot = .rootEnd) -> PaneRearrangeRefusal? {
        guard let edge = drawerEdge(token: token) else { return .drawer }
        exitZoomIfNeeded(animated: false)
        guard layoutTakesDrawerPane(edge, at: slot), let pane = lift(edge) else { return .tooSmall }
        settleEmptied(edge)
        view.layoutSubtreeIfNeeded()
        guard paneCanvas.receive(pane, at: slot) else {
            put(pane, in: edge, revealing: true)
            return .tooSmall
        }
        return nil
    }

    // The drawer closes, so the layout is measured with the room it gives back. Focus Mode hides that room, and the
    // move leaves Focus Mode first.
    func layoutTakesDrawerPane(_ edge: DrawerEdge) -> Bool { layoutTakesDrawerPane(edge, at: .rootEnd) }

    private func layoutTakesDrawerPane(_ edge: DrawerEdge, at slot: PaneSlot) -> Bool {
        guard let panel = drawers[edge]?.panel else { return false }
        if isZoomed { return true }
        view.layoutSubtreeIfNeeded()
        var room = canvas.bounds.size
        if openDrawers.contains(edge) {
            switch edge {
            case .bottom: room.height += panel.frame.height + ChromeMetrics.panelGap
            case .right: room.width += panel.frame.width + ChromeMetrics.panelGap
            }
        }
        return paneCanvas.hasRoomForArrival(in: room, at: slot)
    }

    private func lift(_ edge: DrawerEdge) -> PaneInTransit? {
        guard let drawer = drawers.removeValue(forKey: edge) else { return nil }
        switch edge {
        case .bottom: bottomDrawerAnimationID &+= 1
        case .right: rightDrawerAnimationID &+= 1
        }
        if zoomedPanel == .drawer(edge) { zoomedPanel = nil }
        drawer.panel.removeFromSuperview()
        drawer.surface?.setSizeSyncSuspended(false)
        return PaneInTransit(
            content: drawer.content, token: drawer.token, surfaceID: drawer.surfaceID,
            cwd: drawer.surface?.currentDirectory ?? drawer.pageFolder, record: drawer.record, launch: drawer.launch)
    }

    private func put(_ pane: PaneInTransit, in edge: DrawerEdge, revealing: Bool, transferring: Bool = false) {
        let panel: PanelHostView
        switch pane.content {
        case .terminal(let surface):
            guard let id = pane.surfaceID else { return }
            surface.delegate = self
            panel = makeDrawerPanel(edge: edge, surface: surface, id: id, named: pane.record.name)
            panel.header?.linkState = surface.linkState
            panel.header?.sizeOwner = surface.sizeOwner
            panel.backgroundOverride = surface.backgroundOverride
        case .page(let page):
            page.delegate = self
            panel = makeDrawerPagePanel(edge: edge, page: page)
        }
        routeDrawerNav(of: pane.token, at: edge)
        drawers[edge] = Drawer(
            content: pane.content, panel: panel, token: pane.token, surfaceID: pane.surfaceID,
            pageFolder: pane.content.page == nil ? nil : pane.cwd, record: pane.record, launch: pane.launch)
        let wasOpen = openDrawers.contains(edge)
        setDrawer(edge, open: wasOpen || revealing, seen: false)
        if wasOpen || !revealing || isZoomed || transferring {
            relayoutPanels()
        } else {
            slideDrawer(edge, opening: true)
        }
        syncPanelsShareScreen()
        guard focusedPanel == .drawer(edge), !isCovered(), !isYieldedToFloat, holdsKeyFocus else { return }
        focusDrawer(edge)
    }

    func receive(_ pane: PaneInTransit, floats: [PaneInTransit], at slot: PaneSlot = .rootEnd) -> Bool {
        guard paneCanvas.receive(pane, at: slot) else { return false }
        receive(floats: floats)
        return true
    }

    func receive(floats: [PaneInTransit]) {
        for float in floats { paneFloats.receive(float) }
    }

    var flightTiles: [Int: NSView] { paneCanvas.flightTiles }

    func flightDrawers(includingClosing: Bool = false) -> [Int: NSView] {
        drawers.reduce(into: [:]) { cards, entry in
            let panel = entry.value.panel
            if openDrawers.contains(entry.key) || (includingClosing && Motion.isSlidingDrawer(panel)) {
                cards[entry.value.token] = panel
            }
        }
    }

    // The tiled panes in layout order, with the frame each takes in the canvas.
    var tiledFrames: [(token: Int, frame: CGRect)] {
        let placed = geometry().byToken
        return paneCanvas.orderedTokens.compactMap { token in placed[token].map { (token, $0.frame) } }
    }

    func treePane(showing address: String, of addressOf: (TerminalSurface) -> String?) -> PaneHandle? {
        paneCanvas.paneHandles.first { $0.surface.flatMap(addressOf) == address }
    }

    var pageHandles: [PaneHandle] {
        paneCanvas.pageHandles + drawerHandles.filter { $0.page != nil } + pageFloats.handles
    }

    func closePageFloat() -> Bool { pageFloats.closeTopmost() }

    // Tells whether a page this tab answers for is in Scratch, by the token it has there.
    var scratchToken: ((PageSurface) -> Int?)?
    var onScratchPageChanged: ((PageSurface) -> Void)?

    func scratchHeader(
        for page: PageSurface, folder: @escaping () -> URL?, onControl: @escaping (PaneHeader.Control) -> Void
    ) -> PaneHeader {
        PagePanel(
            controls: [.back, .reload] + ToolFloat.scratch.headerControls, workspace: openedCWD, folder: folder,
            openPages: { [weak self] in self?.openPagesElsewhere?() ?? [] },
            recent: paneCanvas.pageHistory, focusOpenPage: { [weak self] in self?.onFocusOpenPage?($0) },
            openRecentPage: { [weak self] in self?.onOpenRecentPage?($0) }, onControl: onControl,
            onAddressBegin: {}, onFocusRequest: {}
        ).header(for: page)
    }

    func startScratchPage(
        _ launch: PageLaunch, in folder: URL?, restoring stored: LayoutDocument.Page? = nil
    ) -> PaneInTransit {
        let page = makePage(for: launch)
        let token = NavRegistry.shared.mintToken(restoring: stored?.token)
        page.start(
            loading: launch.address, in: folder, restoring: stored, token: token, on: machine(),
            images: paneCanvas.pageImages)
        return PaneInTransit(content: .page(page), token: token, cwd: folder, record: launch.record)
    }

    private func makePage(for launch: PageLaunch) -> PageSurface {
        let page = PageSurface(
            folders: paneCanvas.pageFolders, markdown: MarkdownPage.renderer, baseStylesheet: PageTheme.base,
            fileStylesheet: PageTheme.file, code: MarkdownPage.code, table: TablePage.table,
            favicons: paneCanvas.pageFavicons, agentID: launch.agentID)
        page.delegate = self
        return page
    }

    func openFloatPage(_ page: PageLaunch, cwd: URL?) -> Int {
        pageFloats.open(page, cwd: cwd ?? sessionCWD)
    }

    private func makePageFloats() -> PageFloats {
        let floats = PageFloats(
            host: content, folders: paneCanvas.pageFolders, workspace: openedCWD, favicons: paneCanvas.pageFavicons,
            history: paneCanvas.pageHistory, machine: machine)
        floats.onShown = { [weak self] in self?.yieldFocusToFloat() }
        floats.onTopClosed = { [weak self] in
            guard let self, !self.isCovered() else { return }
            self.restoreUnifiedFocus()
        }
        floats.onPaneTokensReleased = { [weak self] tokens in self?.onPaneTokensReleased?(tokens) }
        floats.onConfirmPageDownload = { [weak paneCanvas] page, name, site, answer in
            guard let paneCanvas else { return answer(false) }
            paneCanvas.page(page, confirmDownload: name, from: site, answer: answer)
        }
        floats.onRequestToast = { [weak self] content in self?.onRequestToast?(content) }
        floats.openPagesElsewhere = { [weak self] in self?.openPagesElsewhere?() ?? [] }
        floats.onFocusOpenPage = { [weak self] in self?.onFocusOpenPage?($0) }
        floats.onOpenRecentPage = { [weak self] in self?.onOpenRecentPage?($0) }
        floats.onOpenLinkInNewTab = { [weak self] in self?.onOpenLinkInNewTab?($0) }
        floats.onPageMessage = { [weak self] page, json in
            guard let handler = self?.onPageMessage else { return "This page has no parent pane." }
            return await handler(page, json)
        }
        return floats
    }

    func openPage(_ page: PageLaunch, beside token: Int, toward side: Direction, cwd: URL?) -> Int? {
        paneCanvas.openPage(page, beside: token, toward: side, cwd: cwd)
    }

    func focusPane(token: Int) {
        if pageFloats.contains(token: token) { return pageFloats.focus(token: token) }
        if let edge = drawerEdge(token: token) { return reveal(edge) }
        if zoomedPanel != .pane || paneCanvas.focusedPaneToken != token { exitZoomIfNeeded(animated: false) }
        paneCanvas.focus(token: token)
    }

    func openPage(_ address: String, toward side: Direction) {
        if isZoomed { return toastZoomBlocked("open a page") }
        guard let anchor = paneCanvas.focusedPaneToken,
            let token = paneCanvas.openPage(
                .init(address: address), beside: anchor, toward: side, cwd: nil)
        else { return NSSound.beep() }
        paneCanvas.focus(token: token)
        if address.isEmpty { editAddress(ofPage: token) }
    }

    func editAddress(ofPage token: Int) { paneCanvas.editAddress(ofPage: token) }

    func close(pane token: Int, by closer: TerminalCloser) {
        if paneFloats.contains(token: token) { return paneFloats.close(token: token, by: closer) }
        if pageFloats.contains(token: token) { return pageFloats.close(token: token) }
        if let edge = drawerEdge(token: token) { return closeDrawer(edge, by: closer) }
        paneCanvas.close(token: token, by: closer)
    }

    func updateRecord(pane token: Int, _ change: (inout PaneRecord) -> Void) {
        if paneFloats.contains(token: token) { return paneFloats.updateRecord(token: token, change) }
        if let edge = drawerEdge(token: token), let drawer = drawers[edge] {
            var record = drawer.record
            change(&record)
            drawers[edge]?.record = record
            return
        }
        paneCanvas.updateRecord(token: token, change)
    }

    // A page an agent floated is in no layout document.
    func holdsPageInLayout(token: Int) -> Bool { isTreePane(token: token) || drawerEdge(token: token) != nil }

    func isTreePane(token: Int) -> Bool { paneCanvas.contains(token: token) }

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
        if tab.right != nil, !isRightOpen { toggleDrawer(.right) }
        if tab.bottom != nil, !isBottomOpen { toggleDrawer(.bottom) }
        switch focus {
        case .right where isRightOpen: focusDrawer(.right)
        case .bottom where isBottomOpen: focusDrawer(.bottom)
        default: focusActivePane()
        }
    }

    // A drawer that never reported a folder opens in the tab's, as a new drawer does.
    func restoreDrawers(
        _ drawers: LayoutDocument.Drawers, view: LayoutViewMemory.Tab?, transit: LayoutTransit? = nil
    ) {
        for (edge, stored, open) in [
            (DrawerEdge.bottom, drawers.bottom, view?.bottomDrawerOpen), (.right, drawers.right, view?.rightDrawerOpen),
        ] {
            if let pane = stored.flatMap({ transit?.take($0) }) {
                put(pane, in: edge, revealing: true)
            } else {
                restoreDrawer(edge, stored, open: open ?? false)
            }
        }
        relayoutPanels()
    }

    private func restoreDrawer(_ edge: DrawerEdge, _ stored: LayoutDocument.Terminal?, open: Bool) {
        guard let stored else { return }
        if let page = stored.page {
            startDrawerPage(
                edge, opening: PageLaunch(address: page.url, record: stored.pageRecord(), agentID: page.agentID),
                in: stored.cwd.map { URL(fileURLWithPath: $0) }, restoring: page)
        } else {
            startDrawerShell(edge, restoring: stored)
            if var drawer = drawers[edge] {
                stored.record?.apply(to: &drawer.record)
                drawers[edge] = drawer
            }
        }
        setDrawer(edge, open: open)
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
        for edge in DrawerEdge.allCases { endDrawer(edge, by: closer, keepingPageImage: keepingPageImages) }
    }

    func drawerStartsTerminal(_ edge: DrawerEdge) -> Bool { drawers[edge] == nil }

    func startDrawer(_ edge: DrawerEdge, command: String?, cwd: URL?, start: SurfaceStart? = nil) {
        guard drawers[edge] == nil else { return }
        startDrawerShell(edge, running: command, in: cwd, start: start)
    }

    func toggleDrawer(_ edge: DrawerEdge) {
        if isZoomed, zoomedPanel != .drawer(edge) {
            return zoomDrawer(edge)
        }
        exitZoomIfNeeded(animated: false)
        let opening = !openDrawers.contains(edge)
        setDrawer(edge, open: opening)
        syncPanelsShareScreen()
        if opening, drawers[edge] == nil { startDrawerShell(edge) }
        slideDrawer(edge, opening: opening)
        if opening {
            focusDrawer(edge)
        } else if focusedPanel == .drawer(edge) {
            let other: DrawerEdge = edge == .bottom ? .right : .bottom
            if openDrawers.contains(other) { focusDrawer(other) } else { paneCanvas.focusActivePane() }
        }
    }

    private func slideDrawer(_ edge: DrawerEdge, opening: Bool) {
        guard !Motion.isReduceMotionEnabled(), view.window != nil else { return relayoutPanels() }
        removeDrawerDividers()
        switch edge {
        case .bottom: animateBottomDrawer(opening: opening)
        case .right: animateRightDrawer(opening: opening)
        }
    }

    // Opens the edge without taking focus. A page there loads the address, and a shell there ends first.
    func openDrawerPage(_ launch: PageLaunch, at edge: DrawerEdge, cwd: URL?) -> Int {
        let wasOpen = openDrawers.contains(edge)
        let folder = cwd ?? sessionCWD
        let token: Int
        if let drawer = drawers[edge], let page = drawer.page, page.takes(launch) {
            token = drawer.token
            takeDrawerPage(edge, record: launch.record, folder: folder)
            page.load(launch, in: folder)
        } else {
            if drawers[edge] != nil { closeDrawer(edge, by: .agent) }
            token = startDrawerPage(edge, opening: launch, in: folder)
        }
        setDrawer(edge, open: true)
        if wasOpen || isZoomed { relayoutPanels() } else { slideDrawer(edge, opening: true) }
        syncPanelsShareScreen()
        return token
    }

    @discardableResult
    private func startDrawerPage(
        _ edge: DrawerEdge, opening launch: PageLaunch, in folder: URL?,
        restoring stored: LayoutDocument.Page? = nil
    ) -> Int {
        let page = makePage(for: launch)
        let token = registerDrawerToken(edge, restoring: stored?.token)
        drawers[edge] = Drawer(
            content: .page(page), panel: makeDrawerPagePanel(edge: edge, page: page), token: token, pageFolder: folder,
            record: launch.record)
        page.start(
            loading: launch.address, in: folder, restoring: stored, token: token, on: machine(),
            images: paneCanvas.pageImages)
        return token
    }

    private func moveDrawerPane(at edge: DrawerEdge) {
        focusDrawer(edge)
        onHeaderControl?(.command(.movePaneTo))
    }

    private func makeDrawerPagePanel(edge: DrawerEdge, page: PageSurface) -> PanelHostView {
        let panel = PagePanel(
            controls: [.back, .reload] + drawerControls(edge), workspace: openedCWD,
            folder: { [weak self] in self?.drawers[edge]?.pageFolder },
            openPages: { [weak self] in self?.openPagesElsewhere?() ?? [] },
            recent: paneCanvas.pageHistory, focusOpenPage: { [weak self] in self?.onFocusOpenPage?($0) },
            openRecentPage: { [weak self] in self?.onOpenRecentPage?($0) },
            onControl: { [weak self] in self?.handle($0, at: edge) },
            onAddressBegin: { [weak self] in self?.markDrawerFocused(edge) },
            onFocusRequest: { [weak self] in self?.focusDrawer(edge) }
        ).host(for: page, movePane: { [weak self] in self?.moveDrawerPane(at: edge) })
        panel.translatesAutoresizingMaskIntoConstraints = false
        panel.header?.onDrag = { [weak self] in self?.dragDrawer(edge, $0, at: $1) }
        return panel
    }

    private func dragDrawer(_ edge: DrawerEdge, _ phase: DragHandle.Phase, at point: NSPoint) {
        onPaneDrag(drawers[edge]?.token, phase, point)
    }

    private func startDrawerShell(
        _ edge: DrawerEdge, restoring restored: LayoutDocument.Terminal? = nil, running program: String? = nil,
        in folder: URL? = nil, start: SurfaceStart? = nil
    ) {
        let configured = edge == .bottom ? bottomDrawerCommand : rightDrawerCommand
        let command = restored == nil ? program ?? configured.flatMap { $0 == "shell" ? nil : $0 } : nil
        let surface = makeSurface()
        surface.delegate = self
        let token = registerDrawerToken(edge, restoring: restored?.pane)
        let surfaceID = SurfaceIDs.mint()
        onSurfacesRegistered?([surfaceID])
        let cwd = restored?.cwd.map { URL(fileURLWithPath: $0) } ?? folder ?? sessionCWD
        let launch = drawerConfig(command: command, token: token, cwd: cwd)
        drawers[edge] = Drawer(
            content: .terminal(surface),
            panel: makeDrawerPanel(edge: edge, surface: surface, id: surfaceID, named: restored?.record?.name),
            token: token, surfaceID: surfaceID, launch: launch)
        (start ?? startSurface)(surface, surfaceID, launch, [:])
        announceLaunch(surfaceID, command)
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

    private func registerDrawerToken(_ edge: DrawerEdge, restoring: Int? = nil) -> Int {
        let token = NavRegistry.shared.mintToken(restoring: restoring)
        routeDrawerNav(of: token, at: edge)
        return token
    }

    private func routeDrawerNav(of token: Int, at edge: DrawerEdge) {
        NavRegistry.shared.register(token: token) { [weak self] dir in
            guard let self, self.focusedPanel == .drawer(edge), self.drawers[edge]?.token == token else { return }
            self.navigate(dir)
        }
    }

    private func endDrawer(_ edge: DrawerEdge, by closer: TerminalCloser, keepingPageImage: Bool = false) {
        guard let drawer = drawers.removeValue(forKey: edge) else { return }
        drawer.content.end(by: closer)
        if drawer.page != nil, !keepingPageImage { paneCanvas.discardImage(of: drawer.token) }
        onPaneTokensReleased?([drawer.token])
        NavRegistry.shared.unregister(token: drawer.token)
        drawer.surfaceID.map { onSurfacesReleased?([$0]) }
    }

    func restoreUnifiedFocus() {
        if pageFloats.focusTopmost() { return }
        guard case .drawer(let edge) = focusedPanel else { return paneCanvas.focusActivePane() }
        focusDrawer(edge)
    }

    private func drawerControls(_ edge: DrawerEdge) -> [PaneHeader.Control] {
        [edge == .bottom ? .hideBottomDrawer : .hideRightDrawer, .focusMode, .close]
    }

    private func handle(_ control: PaneHeader.Control, at edge: DrawerEdge) {
        switch control {
        case .hideBottomDrawer, .hideRightDrawer:
            guard openDrawers.contains(edge) else { return }
        default:
            focusDrawer(edge)
        }
        control.chord.map { onHeaderControl?($0) }
    }

    private func makeDrawerPanel(
        edge: DrawerEdge, surface: TerminalSurface, id: SurfaceID, named name: String?
    ) -> PanelHostView {
        let header = PaneHeader(
            content: drawerContent(surface, id: id, named: name),
            controls: drawerControls(edge),
            onControl: { [weak self] in self?.handle($0, at: edge) })
        header.showNotices(of: surface)
        header.onDrag = { [weak self] in self?.dragDrawer(edge, $0, at: $1) }
        PaneMenu.attach(to: header) { [weak self, weak surface] header in
            PaneMenu.groups(
                of: header, lead: [PaneMenu.copyPath(of: surface)],
                movePane: { [weak self] in self?.moveDrawerPane(at: edge) })
        }
        let panel = PanelHostView(
            content: surface.view,
            header: header,
            onFocusRequest: { [weak self] in self?.focusDrawer(edge) })
        panel.translatesAutoresizingMaskIntoConstraints = false
        return panel
    }

    private func drawerContent(_ surface: TerminalSurface, id: SurfaceID, named name: String?) -> PaneHeader.Content {
        PaneHeader.Content(
            named: name, running: running(id, surface), on: surface, directory: surface.currentDirectory)
    }

    func refreshFloatControls() { paneCanvas.refreshFloatControls() }

    func refreshHeaders() {
        paneCanvas.refreshHeaders()
        for edge in DrawerEdge.allCases { refreshDrawerHeader(edge) }
    }

    private func refreshDrawerHeader(_ edge: DrawerEdge) {
        guard let drawer = drawers[edge], let header = drawer.panel.header else { return }
        switch drawer.content {
        case .page(let page): PagePanel.refresh(header, showing: page, workspace: openedCWD)
        case .terminal(let surface):
            drawer.surfaceID.map {
                header.content = drawerContent(surface, id: $0, named: drawer.record.name)
            }
        }
    }

    private func focusDrawer(_ edge: DrawerEdge) {
        focusedPanel = .drawer(edge)
        isYieldedToFloat = false
        paneCanvas.setPanesFocused(false)
        drawers[edge]?.focus()
        syncDrawerFocus()
        onFocusChanged?()
    }

    // The address field holds the keyboard, so the drawer takes focus without handing it to the page.
    private func markDrawerFocused(_ edge: DrawerEdge) {
        guard focusedPanel != .drawer(edge) else { return }
        focusedPanel = .drawer(edge)
        isYieldedToFloat = false
        paneCanvas.setPanesFocused(false)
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
        for (edge, drawer) in drawers {
            drawer.panel.isFocused = showsBorder && focused == .drawer(edge)
            drawer.surface?.setFocused(renders && focused == .drawer(edge))
        }
    }

    private func paneGainedFocus() {
        focusedPanel = .pane
        isYieldedToFloat = false
        paneCanvas.setPanesFocused(true)
        syncDrawerFocus()
        onFocusChanged?()
    }

    func toggleZoom() {
        guard !isCovered() else { return }
        flyingZoom(of: focusedPaneToken) { switchZoom() }
    }

    // Focus Mode moves a card between its place in the layout and the whole tab, as docking a float does.
    private func flyingZoom(of token: Int?, _ change: () -> Void) {
        let flight = token.flatMap { token in
            (view.window as? HostWindow).flatMap {
                TabPaneFlight(in: $0, tab: self, moving: token, including: flightDrawers())
            }
        }
        change()
        flight?.play(including: flightDrawers())
    }

    private func switchZoom() {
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
            paneCanvas.zoomFocusedLeaf()
        case .drawer(let edge):
            guard openDrawers.contains(edge), let panel = drawers[edge]?.panel else { return }
            panel.isZoomed = true
            zoomedPanel = .drawer(edge)
            relayoutPanels()
            panel.superview?.layoutSubtreeIfNeeded()
        }
    }

    private func exitZoom() {
        switch zoomedPanel {
        case .pane:
            zoomedPanel = nil
            relayoutPanels()
            view.layoutSubtreeIfNeeded()
            paneCanvas.unzoom()
        case .drawer(let edge):
            for drawer in drawers.values { drawer.panel.isZoomed = false }
            zoomedPanel = nil
            relayoutPanels()
            drawers[edge]?.panel.superview?.layoutSubtreeIfNeeded()
        case nil: return
        }
    }

    // Unanimated when a drawer slide follows, so one motion carries the change.
    @discardableResult func exitZoomIfNeeded(animated: Bool = true) -> Bool {
        guard isZoomed else { return false }
        if animated { flyingZoom(of: focusedPaneToken) { exitZoom() } } else { exitZoom() }
        return true
    }

    // In Focus Mode a drawer open behind the zoom looks closed, so either one comes up zoomed. Nothing flies: it has
    // no place on screen to come from.
    private func zoomDrawer(_ edge: DrawerEdge) {
        let fromPane = zoomedPanel == .pane
        setDrawer(edge, open: true)
        if drawers[edge] == nil { startDrawerShell(edge) }
        for (other, drawer) in drawers { drawer.panel.isZoomed = other == edge }
        zoomedPanel = .drawer(edge)
        relayoutPanels()
        if fromPane { paneCanvas.unzoom() }
        focusDrawer(edge)
        drawers[edge]?.panel.superview?.layoutSubtreeIfNeeded()
    }

    private(set) var paneDrag: PaneDrag?

    private var zoomBlockToasts = ToastThrottle<String>()

    private var rearrangeToasts = ToastThrottle<PaneRearrangement>()

    private var focusUnavailableToasts = ToastThrottle<Bool>()

    private var noNeighborToasts = ToastThrottle<Direction>()

    private static var focusModeChord: String {
        LoadedConfig.current.keymap.chords(of: .command(.toggleFocusMode)).first?.displayGlyph ?? "Focus Mode"
    }

    private func toastZoomBlocked(_ verb: String) {
        guard zoomBlockToasts.allows(verb) else { return }
        onRequestToast?(Self.zoomBlockedToast(verb))
    }

    static func zoomBlockedToast(_ verb: String) -> ToastContent {
        ToastContent(variant: .info, title: "Focus Mode", message: "Exit Focus Mode (\(focusModeChord)) to \(verb).")
    }

    private func toastRearrangeRefused(_ refusal: PaneRearrangeRefusal, _ change: PaneRearrangement) {
        guard rearrangeToasts.allows(change) else { return }
        onRequestToast?(Self.rearrangeRefusedToast(refusal, change))
    }

    static func rearrangeRefusedToast(_ refusal: PaneRearrangeRefusal, _ change: PaneRearrangement) -> ToastContent {
        let message =
            refusal == .tooSmall
            ? "The panes don't fit that way.\nEach needs \(Int(PaneFloor.width)) × \(Int(PaneFloor.height)) pt."
            : "A drawer is not part of the layout.\nFocus a pane first."
        return ToastContent(
            variant: .info, title: CommandCatalog.title(for: .command(change.command)), message: message)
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
        let action: KeyAction
        let word: String
        switch direction {
        case .left:
            action = .command(.navLeft)
            word = "left"
        case .right:
            action = .command(.navRight)
            word = "right"
        case .up:
            action = .command(.navUp)
            word = "up"
        case .down:
            action = .command(.navDown)
            word = "down"
        }
        return ToastContent(
            variant: .info,
            title: CommandCatalog.title(for: action),
            message: "No pane \(word) to focus\(hint.map { "\n\($0)" } ?? "")")
    }

    // Pane leaf ids are non-negative, so drawer sentinels cannot collide with them.
    private static func panelID(_ edge: DrawerEdge) -> PaneID { PaneID(edge == .bottom ? Int.min : Int.min + 1) }

    private var navReturn: [PaneID: [Direction: PaneID]] = [:]

    // In Focus Mode nothing else is on screen, so left reaches the docked sidebar as from a left-edge pane, keeping the zoom.
    func navigate(_ direction: Direction) {
        if isZoomed {
            if direction == .left, focusPastLeftEdge?() == true { return }
            toastZoomBlocked("navigate")
            return
        }
        var frames = paneCanvas.leafFrames(in: content)
        for (edge, drawer) in drawers where openDrawers.contains(edge) {
            frames[Self.panelID(edge)] = flippedFrame(of: drawer.panel)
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
        order += DrawerEdge.allCases.filter(openDrawers.contains).map { Self.panelID($0) }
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
        guard case .drawer(let edge) = focusedPanel else { return paneCanvas.focusedLeafID }
        return Self.panelID(edge)
    }

    private func focusPanel(_ id: PaneID) {
        if let edge = DrawerEdge.allCases.first(where: { Self.panelID($0) == id }) { return focusDrawer(edge) }
        paneCanvas.focusLeaf(id)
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
        case .drawer(.bottom):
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
        case .drawer(.right):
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
        return DrawerSizing(axis: axis, maxFraction: Self.maxDrawerFraction).ratio(for: ratio * axis + deltaPixels)
    }

    private func removeDrawerDividers() {
        for divider in drawerDividers.values { divider.removeFromSuperview() }
        drawerDividers.removeAll()
    }

    private func drawerDivider(_ edge: DrawerEdge) -> SplitDivider {
        if let divider = drawerDividers[edge] { return divider }
        let divider = SplitDivider(axis: edge == .right ? .vertical : .horizontal) { [weak self] center, axis in
            self?.resizeDrawer(edge, center: center, axis: axis)
        }
        content.addSubview(divider)
        drawerDividers[edge] = divider
        return divider
    }

    private func resizeDrawer(_ edge: DrawerEdge, center: CGFloat, axis: CGFloat) {
        guard !isZoomed, activeDrawerSlides == 0, paneDrag == nil, openDrawers.contains(edge),
            let panel = drawers[edge]?.panel, let room = paneCanvas.roomAboveFloors
        else { return }
        let ratio = DrawerSizing(axis: axis, maxFraction: Self.maxDrawerFraction).draggedRatio(
            center: center, gap: ChromeMetrics.panelGap,
            current: edge == .right ? panel.frame.width : panel.frame.height,
            room: edge == .right ? room.width : room.height)
        switch edge {
        case .right:
            guard rightDrawerRatio != ratio else { return }
            rightDrawerRatio = ratio
        case .bottom:
            guard bottomDrawerRatio != ratio else { return }
            bottomDrawerRatio = ratio
        }
        relayoutPanels()
    }

    private func flippedFrame(of panel: NSView) -> CGRect { PaneGeometry.flipped(panel, in: content) }

    // A drawer or float is measured in `root`, the window's content view unless a test passes its own.
    func geometry(
        in root: NSView? = nil, shownFloat: SurfaceID? = nil, shownScratch: PaneHandle? = nil
    ) -> PaneGeometry {
        view.layoutSubtreeIfNeeded()
        let drawsCanvas = canvas.superview != nil
        var byToken = [Int: PaneGeometry.Placed]()
        if drawsCanvas {
            byToken = paneCanvas.paneFrames().mapValues { PaneGeometry.Placed(frame: $0, inWindow: false) }
        }
        if let root = root ?? view.window?.contentView {
            let pages = drawerHandles.filter { $0.page != nil }
            for pane in paneHandles + pages + [shownScratch].compactMap(\.self) {
                let isDrawn =
                    switch pane.location {
                    case .tree: false
                    case .drawer(let edge): openDrawers.contains(edge)
                    case .float: pane.surfaceID == shownFloat
                    case .scratch: true
                    }
                guard isDrawn, let view = pane.surface?.view ?? pane.page?.view,
                    let chrome = PaneGeometry.chrome(of: view),
                    chrome.isDescendant(of: root)
                else {
                    continue
                }
                byToken[pane.token] = PaneGeometry.Placed(frame: PaneGeometry.flipped(chrome, in: root), inWindow: true)
            }
        }
        return PaneGeometry(canvas: drawsCanvas ? canvas.bounds.size : nil, byToken: byToken)
    }

    private func location(ofPane token: Int) -> PaneHandle.Location? {
        (paneHandles + pageHandles).first { $0.token == token }?.location
    }

    enum ResizeRefusal: Error {
        case focusMode, noSplit, drawer, float
    }

    func resize(token: Int, axis: SplitAxis, to size: PaneExtent) -> Result<CGRect, ResizeRefusal> {
        switch location(ofPane: token) {
        case .drawer?: return .failure(.drawer)
        case .float?, .scratch?: return .failure(.float)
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
        case .drawer(let edge): return drawers[edge]?.panel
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
        for drawer in drawers.values { drawer.panel.reapplyChromeLayout() }
        relayoutPanels()
        view.layoutSubtreeIfNeeded()
    }

    var panelHosts: [PanelHostView] {
        paneCanvas.panelHosts + drawers.values.map(\.panel)
    }

    private func beginDrawerSlide() {
        (view.window as? HostWindow)?.paneFlights.cancel(in: view)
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
            duration: opening ? Motion.pageSlideDuration : Motion.leaveDuration,
            beforeSlide: { [weak self] in self?.beginDrawerSlide() },
            completion: { [weak self] in
                guard let self else { return }
                let isLastSlide = self.activeDrawerSlides <= 1
                if isCurrent() {
                    if !opening { self.setAttached(panel, false) }
                    panel.layer?.transform = CATransform3DIdentity
                    if isLastSlide { self.relayoutPanels(interruptingFlight: false) }
                }
                self.endDrawerSlide()
            })
    }

    private func canvasInset(from edge: DrawerEdge) -> CGFloat {
        switch edge {
        case .bottom: content.isFlipped ? content.bounds.maxY - canvas.frame.maxY : canvas.frame.minY
        case .right: content.bounds.maxX - canvas.frame.maxX
        }
    }

    private func animateBottomDrawer(opening: Bool) {
        guard let bottomPanel = bottomDrawerPanel else {
            relayoutPanels()
            return
        }
        content.layoutSubtreeIfNeeded()
        let target = max(0, content.bounds.height * bottomDrawerRatio)
        let slide = target + ChromeMetrics.panelGap
        let start = Motion.isSlidingDrawer(bottomPanel) ? -canvasInset(from: .bottom) : opening ? 0 : -slide

        NSLayoutConstraint.deactivate(tileConstraints)
        setAttached(bottomPanel, true)
        let canvasBottomC = canvas.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: start)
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
        let start = Motion.isSlidingDrawer(rightPanel) ? -canvasInset(from: .right) : opening ? 0 : -slide

        NSLayoutConstraint.deactivate(tileConstraints)
        setAttached(rightPanel, true)
        let canvasTrailingC = canvas.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: start)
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
                equalTo: content.trailingAnchor, constant: start)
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

    private func relayoutPanels(interruptingFlight: Bool = true) {
        if interruptingFlight { (view.window as? HostWindow)?.paneFlights.cancel(in: view) }
        if paneDrag != nil { onPaneDrag(nil, .cancelled, .zero) }
        NSLayoutConstraint.deactivate(tileConstraints)
        tileConstraints = []

        let effectiveZoom = self.effectiveZoom
        if effectiveZoom != nil || !drawerDividers.keys.allSatisfy(openDrawers.contains) {
            removeDrawerDividers()
        }

        let canvasVisible: Bool
        let bottomVisible: Bool
        let rightVisible: Bool
        if let z = effectiveZoom {
            canvasVisible = z == .pane
            bottomVisible = z == .drawer(.bottom)
            rightVisible = z == .drawer(.right)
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
            let divider = drawerDivider(.right)
            cs += [
                divider.leadingAnchor.constraint(equalTo: canvas.trailingAnchor),
                divider.trailingAnchor.constraint(equalTo: rightPanel.leadingAnchor),
                divider.topAnchor.constraint(equalTo: rightPanel.topAnchor),
                divider.bottomAnchor.constraint(equalTo: rightPanel.bottomAnchor),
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
            let divider = drawerDivider(.bottom)
            cs += [
                divider.topAnchor.constraint(equalTo: canvas.bottomAnchor),
                divider.bottomAnchor.constraint(equalTo: bottomPanel.topAnchor),
                divider.leadingAnchor.constraint(equalTo: bottomPanel.leadingAnchor),
                divider.trailingAnchor.constraint(equalTo: bottomPanel.trailingAnchor),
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
        guard drawerEdge(showing: s) != nil else { return }
        onSurfaceEvent?(s, event)
    }
    func surface(_ s: TerminalSurface, wantsToOpenRemoteFile link: RemoteFileLink) {
        relay(s, .openRemoteFile(link))
    }
    func surface(_ s: TerminalSurface, wantsToOpenRemotePage link: RemoteWebLink) {
        relay(s, .openRemotePage(link))
    }
    func surface(_ s: TerminalSurface, heldLink link: HeldLink) {
        relay(s, .heldLink(link))
    }
    func surface(_ s: TerminalSurface, wantsMenuAt point: CGPoint, link: TerminalLink?) {
        relay(s, .menuWanted(at: point, link: link))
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
        drawerEdge(showing: s).map(focusDrawer)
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
        guard let edge = drawerEdge(showing: s) else { return }
        refreshDrawerHeader(edge)
        onLayoutChanged?()
    }

    private func drawerSurfaceID(of s: TerminalSurface) -> SurfaceID? {
        drawerEdge(showing: s).flatMap { drawers[$0]?.surfaceID }
    }
    private func drawerPanel(showing s: TerminalSurface) -> PanelHostView? {
        drawerEdge(showing: s).flatMap { drawers[$0]?.panel }
    }
    func surface(_ s: TerminalSurface, linkStateDidChange state: TerminalLinkState) {
        drawerPanel(showing: s)?.header?.linkState = state
    }
    func surface(_ s: TerminalSurface, sizeOwnerDidChange owner: TerminalSizeOwner?) {
        drawerPanel(showing: s)?.header?.sizeOwner = owner
    }
    func surface(_ s: TerminalSurface, backgroundDidChange color: Rgb) {
        drawerPanel(showing: s)?.backgroundOverride = color
    }
    func surface(_ s: TerminalSurface, hoveredLinkDidChange url: String?) {
        if let panel = drawerPanel(showing: s) { LinkPreviewPresenter.shared.update(url, near: panel) }
    }
    func surface(_ s: TerminalSurface, reattachedWithLabels labels: [String: String]) -> [String: String] {
        guard let edge = drawerEdge(showing: s), var record = drawers[edge]?.record else { return [:] }
        let saved = LayoutDocument.Record(record)
        let unlabeled = record.load(labels)
        drawers[edge]?.record = record
        drawers[edge]?.surfaceID.map { onSurfaceEvent?(s, .recordLoaded($0, record)) }
        if LayoutDocument.Record(record) != saved { onLayoutChanged?() }
        return unlabeled
    }
    func surface(_ s: TerminalSurface, labelsDidChange labels: [String: String]) {
        drawerSurfaceID(of: s).map { onSurfaceEvent?(s, .labelsChanged($0, labels)) }
    }
    func surfaceDidExit(_ s: TerminalSurface, code: Int32?) {
        guard let edge = drawerEdge(showing: s) else { return }
        onSurfaceExited?(s)
        closeDrawer(edge, by: .agent)
    }

    private func closeDrawer(_ edge: DrawerEdge, by closer: TerminalCloser) {
        if zoomedPanel == .drawer(edge) { zoomedPanel = nil }
        drawers[edge]?.panel.removeFromSuperview()
        endDrawer(edge, by: closer)
        settleEmptied(edge)
    }

    private func settleEmptied(_ edge: DrawerEdge) {
        setDrawer(edge, open: false)
        relayoutPanels()
        guard focusedPanel == .drawer(edge) else { return }
        if isCovered() || isYieldedToFloat {
            focusedPanel = .pane
        } else if holdsKeyFocus {
            paneCanvas.focusActivePane()
        } else {
            paneGainedFocus()
        }
    }

    func surfaceDidFailToStart(_ s: TerminalSurface) {
        guard let edge = drawerEdge(showing: s) else { return }
        warnSurfaceFailed(descriptor: edge == .bottom ? "The bottom drawer" : "The right drawer")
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

extension TabController: PageSurfaceDelegate {
    func pageDidChange(_ page: PageSurface) {
        PageFailureView.reflect(page)
        paneCanvas.pageHistory.record(page)
        guard let edge = drawerEdge(showing: page) else { return onScratchPageChanged?(page) ?? () }
        refreshDrawerHeader(edge)
        onLayoutChanged?()
    }

    func pageWantsFocus(_ page: PageSurface) {
        guard let edge = drawerEdge(showing: page), focusedPanel != .drawer(edge) else { return }
        focusDrawer(edge)
    }

    func page(_ page: PageSurface, confirmDownload name: String, from site: String, answer: @escaping (Bool) -> Void) {
        paneCanvas.page(page, confirmDownload: name, from: site, answer: answer)
    }

    func page(_ page: PageSurface, ended download: PageDownloads.Item) { paneCanvas.page(page, ended: download) }

    func page(_ page: PageSurface, open url: URL, in destination: PageLinkDestination) {
        paneCanvas.page(page, open: url, in: destination)
    }

    func pageCanOpenBeside(_ page: PageSurface) -> Bool { false }

    func pageDidFinishLoad(_ page: PageSurface) {
        let drawer = drawerEdge(showing: page).flatMap { drawers[$0]?.token }
        guard let token = drawer ?? scratchToken?(page) else { return }
        paneCanvas.keepImage(of: page, for: token)
    }

    func page(_ page: PageSurface, didSendMessage json: String) async -> String? {
        guard let onPageMessage else { return "This page has no parent pane." }
        return await onPageMessage(page, json)
    }
}
