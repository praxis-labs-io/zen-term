import AppKit
import AppLog
import ControlProtocol
import LayoutKit
import PageKit
import PaneKit
import TerminalKit

final class PaneCanvasController: NSObject {
    let canvasView = NSView()

    private var tree: PaneTree { didSet { onLayoutChanged?() } }
    private lazy var registry = PaneSurfaceRegistry(makeSurface: makeSurface) { [weak self] agentID in
        PageSurface(
            folders: self?.pageFolders, markdown: MarkdownPage.renderer, baseStylesheet: PageTheme.base,
            fileStylesheet: PageTheme.file, code: MarkdownPage.code, table: TablePage.table,
            favicons: self?.pageFavicons, agentID: agentID)
    }
    private let makeSurface: () -> TerminalSurface
    private var cwdByLeaf: [PaneID: URL] = [:]
    private var hostByLeaf: [PaneID: PanelHostView] = [:]
    private var launchByLeaf: [PaneID: TerminalSurfaceConfig] = [:]
    private let startSurface: SurfaceStart
    private var tokenByLeaf: [PaneID: Int] = [:]
    private var restoredTokenByLeaf: [PaneID: Int] = [:]
    private var surfaceIDByLeaf: [PaneID: SurfaceID] = [:]
    /// Consumed on first start; a split never inherits it.
    private var startupCommandByLeaf: [PaneID: PaneProgram] = [:]
    private var mainLeaf: PaneID?
    private var recordByLeaf: [PaneID: PaneRecord] = [:]
    // A restored page's leaf before its `PageSurface` exists: the history and scroll it comes back to.
    private var storedPagesByLeaf: [PaneID: LayoutDocument.Page] = [:]
    var pageImages = PageImageStore.shared
    var pageHistory = PageHistory.shared
    var pageFolders: PageFolderServer? = PageFolders.shared
    var pageFavicons: PageFavicons? = PaneCanvasController.chipFavicons
    static let chipFavicons = PageFavicons(side: IconBadge.Size.regular.imageSide)
    var workspaceEnv: [String: String]
    // The tab's folder, which a page's file address reads relative to.
    let workspaceFolder: URL?
    private let machine: () -> ShellMachine
    private let backingScale: CGFloat?
    private var nextID = 1

    private var zoomedLeaf: PaneID?
    var isZoomed: Bool { zoomedLeaf != nil }

    // Focus Mode on a lone pane with no drawer beside it would fill the space the pane already fills.
    var canEnterFocusMode: Bool { tree.leafIDs.count > 1 || sharesScreen }

    private var splitViewByID: [SplitID: SplitContainerView] = [:]

    /// Spared by `rebuildViews`, so a reconcile doesn't snap a fade away.
    private var dissolvingHosts: [NSView] = []

    private var panesHoldFocus = true

    private let isCovered: () -> Bool

    private static let resizeStep: Double = 0.04

    /// Fires only when the last shell exits on its own; a ⌘W goes through `closeFocused()`.
    var onLastPaneClosed: ((TerminalCloser) -> Void)?

    var onPanesRemoved: (([PaneID]) -> Void)?

    var onPaneTokensReleased: (([Int]) -> Void)?

    var onTitleChanged: (() -> Void)?

    var onLayoutChanged: (() -> Void)?

    var onFocusChanged: (() -> Void)?

    var onSurfaceEvent: ((TerminalSurface, SurfaceEvent) -> Void)?

    var onSocketFocus: ((Direction) -> Void)?

    var onNotification: ((SurfaceID, TerminalNotification) -> Void)?

    var onCommandFinished: ((SurfaceID, TerminalCommandResult) -> Void)?

    var onProgress: ((SurfaceID, TerminalProgress?) -> Void)?

    var onProgramStatus: ((SurfaceID, TerminalProgramStatus?) -> Void)?
    // Every surface, focused or not: an agent working in a background split still reports.
    var onTitle: ((SurfaceID, String) -> Void)?
    var onProgramLaunched: ((SurfaceID, String) -> Void)?

    var onSurfacesRegistered: (([SurfaceID]) -> Void)?

    var onSurfacesReleased: (([SurfaceID]) -> Void)?

    var onSurfaceExited: ((TerminalSurface) -> Void)?

    var onZoomEnded: (() -> Void)?

    var onHeaderControl: ((ReservedChord) -> Void)?
    var movesToFloat: ((Int) -> Bool)?
    // The token is nil once the pane has gone, which ends its drag.
    var onHeaderDrag: ((Int?, DragHandle.Phase, NSPoint) -> Void)?

    var running: (SurfaceID, TerminalSurface) -> PaneIdentity.Running = { PaneIdentity.running(in: $1) }
    var reportedTask: (SurfaceID, TerminalSurface) -> String? = { _, _ in nil }

    var onSurfaceStartFailed: ((_ retry: @escaping () -> Void, _ close: @escaping () -> Void) -> Void)?
    var onRequestToast: ((ToastContent) -> Void)?
    var openPagesElsewhere: (() -> [PageAddressList.OpenPage])?
    var onFocusOpenPage: ((Int) -> Void)?
    var onOpenRecentPage: ((RecentPage) -> Void)?
    var onOpenLinkInNewTab: ((URL) -> Void)?
    var onConfirmPageDownload: ((ConfirmPrompt, @escaping (Bool) -> Void) -> Void)?
    var onPageMessage: ((PageSurface, String) async -> String?)?

    private func clearZoomIfLeafGone() {
        if let z = zoomedLeaf, !tree.leafIDs.contains(z) {
            zoomedLeaf = nil
            onZoomEnded?()
        }
    }

    var removedWorktree: () -> WorktreeOrigin? = { nil }
    var refusesSplit: () -> Bool = { false }

    /// Prefers the live process cwd, so inheritance works without OSC 7.
    var focusedCWD: URL? {
        registry.surface(for: tree.focusedLeaf)?.currentDirectory ?? cwdByLeaf[tree.focusedLeaf]
    }

    var paneCount: Int { tree.leafIDs.count }

    var allSurfaces: [TerminalSurface] { registry.allSurfaces }

    /// `allSurfaces` comes off a dictionary and has no order.
    var orderedLeafIDs: [PaneID] { tree.leafIDs }

    func surface(for id: PaneID) -> TerminalSurface? { registry.surface(for: id) }

    var focusedScrollTarget: (surface: TerminalSurface, panel: PanelHostView)? {
        guard let surface = registry.surface(for: tree.focusedLeaf),
            let panel = hostByLeaf[tree.focusedLeaf]
        else { return nil }
        return (surface, panel)
    }

    var focusedPaneIsBusy: Bool {
        registry.surface(for: tree.focusedLeaf)?.isBusy ?? false
    }

    var focusedPaneToken: Int? { tokenByLeaf[tree.focusedLeaf] }

    var focusedPaneIsVim: Bool {
        guard let token = focusedPaneToken else { return false }
        return NavRegistry.shared.isVim(token: token)
    }

    var title: String {
        if let page = registry.page(for: tree.focusedLeaf) { return PaneIdentity.pageTitle(page.title) }
        let surface = registry.surface(for: tree.focusedLeaf)
        if let surface, let id = surfaceIDByLeaf[tree.focusedLeaf], let task = reportedTask(id, surface) { return task }
        return PaneIdentity.tabTitle(
            title: surface?.title, directory: surface?.currentDirectory ?? cwdByLeaf[tree.focusedLeaf])
    }

    // The OS's name for a program names one whose arguments its machine would not show (`sudo`).
    static func runningProgram(in surface: TerminalSurface) -> String? {
        guard let foreground = surface.foreground, !foreground.atShell else { return nil }
        let arguments = foreground.argv
        if !arguments.isEmpty {
            if ProcessArguments.isInteractiveShell(arguments) { return nil }
            if let name = ProcessArguments.commandName(from: arguments) { return name }
        }
        return jobName(fromCommand: foreground.name)
    }

    static func jobName(fromCommand command: String) -> String? {
        command.isEmpty || ProcessArguments.isInteractiveShell([command]) ? nil : command
    }

    init(
        initialCWD: URL? = nil, initialCommand: PaneProgram? = nil, env: [String: String] = [:],
        restoring layout: LayoutDocument.Pane? = nil, focusedPane: Int = 0, mainPane: Int? = 0,
        backingScale: CGFloat? = nil, initialPage: PageLaunch? = nil, arriving: PaneInTransit? = nil,
        transit: LayoutTransit? = nil, isCovered: @escaping () -> Bool = { false },
        machine: @escaping () -> ShellMachine = { .thisMac },
        makeSurface: @escaping () -> TerminalSurface = TerminalSurfaceFactory.make,
        startSurface: @escaping SurfaceStart = startSurfaceNow
    ) {
        let firstLeaf = PaneID(1)
        self.machine = machine
        self.startSurface = startSurface
        self.tree = PaneTree(singleLeaf: firstLeaf)
        self.makeSurface = makeSurface
        self.workspaceEnv = env
        workspaceFolder = initialCWD
        self.backingScale = backingScale
        self.isCovered = isCovered
        super.init()
        nextID = 2
        if let layout {
            nextID = 1
            cwdByLeaf = [:]
            var kept: [String: PaneID] = [:]
            var keptPages: [Int: PaneID] = [:]
            let root = restoredNode(
                layout, fallbackCWD: initialCWD, transit: transit, kept: &kept, keptPages: &keptPages)
            let leaves = root.leafIDs
            tree = PaneTree(root: root, focusedLeaf: leaves[min(max(focusedPane, 0), leaves.count - 1)])
        } else if let initialCWD {
            cwdByLeaf[firstLeaf] = initialCWD
        }
        if layout == nil, let initialPage {
            registry.open(firstLeaf, as: .page(address: initialPage.address, agentID: initialPage.agentID))
            recordByLeaf[firstLeaf] = initialPage.record
        }
        let leaves = tree.leafIDs
        if let mainPane, leaves.indices.contains(mainPane), initialCommand != nil || layout != nil {
            mainLeaf = leaves[mainPane]
            startupCommandByLeaf[leaves[mainPane]] = initialCommand
        }
        if layout == nil, let arriving { take(arriving, as: firstLeaf) }
        canvasView.wantsLayer = true
        canvasView.layer?.backgroundColor = NSColor.clear.cgColor
    }

    private func mintPaneID() -> PaneID {
        defer { nextID += 1 }
        return PaneID(nextID)
    }
    private func mintSplitID() -> SplitID {
        defer { nextID += 1 }
        return SplitID(nextID)
    }

    /// Only the focused pane may hand off, so a stale or background `focus` is dropped.
    private func registerNavToken(for id: PaneID) -> Int {
        let token = NavRegistry.shared.mintToken(restoring: restoredTokenByLeaf.removeValue(forKey: id))
        routeNav(of: token, to: id)
        return token
    }

    private func routeNav(of token: Int, to id: PaneID) {
        tokenByLeaf[id] = token
        NavRegistry.shared.register(token: token) { [weak self] dir in
            guard let self, self.focusedPaneToken == token else { return }
            self.onSocketFocus?(dir)
        }
    }

    private func navEnv(token: Int) -> [String: String] {
        PaneEnvironment.variables(base: workspaceEnv, token: token)
    }

    func start() {
        reconcileAndRender(endingRemovedBy: .agent)
        focusFrontmost()
    }

    // Terminals take their tokens before pages, so a page claiming a live terminal's token never takes its reattach.
    private func reconcileAndRender(endingRemovedBy closer: TerminalCloser) {
        let diff = paneDiff(from: Array(registry.ids), to: tree.leafIDs)
        let removedPages = Set(diff.removed.filter { registry.page(for: $0) != nil })
        let created = registry.apply(diff, endingRemovedBy: closer)
        var registered: [(SurfaceID, PaneID)] = []
        for (id, content, opening) in created.filter({ $0.content.page == nil })
            + created.filter({ $0.content.page != nil })
        {
            let token = registerNavToken(for: id)
            if case .page(let page) = content, case .page(let address, _) = opening {
                startPage(page, loading: address, in: id, token: token)
                continue
            }
            guard case .terminal(let surface) = content else { continue }
            surface.delegate = self
            let surfaceID = SurfaceIDs.mint()
            surfaceIDByLeaf[id] = surfaceID
            registered.append((surfaceID, id))
            let launchedCommand = startupCommandByLeaf.removeValue(forKey: id)
            let launch = launching(id, token: token, command: launchedCommand?.command)
            startSurface(surface, surfaceID, launch, recordByLeaf[id]?.serverLabels ?? [:])
            if let program = launchedCommand { onProgramLaunched?(surfaceID, program.command) }
            Log.info("surface started (pane \(id))", category: .surface)
        }
        storedPagesByLeaf.removeAll()
        var released: [SurfaceID] = []
        var releasedTokens: [Int] = []
        for id in diff.removed {
            Log.info("\(removedPages.contains(id) ? "page" : "surface") stopped (pane \(id))", category: .surface)
            cwdByLeaf[id] = nil
            hostByLeaf[id] = nil
            launchByLeaf[id] = nil
            recordByLeaf[id] = nil
            if let surfaceID = surfaceIDByLeaf.removeValue(forKey: id) { released.append(surfaceID) }
            if let token = tokenByLeaf.removeValue(forKey: id) {
                NavRegistry.shared.unregister(token: token)
                releasedTokens.append(token)
                if removedPages.contains(id) { discardImage(of: token) }
            }
        }
        if !registered.isEmpty { onSurfacesRegistered?(registered.map(\.0)) }
        if !released.isEmpty { onSurfacesReleased?(released) }
        if !diff.removed.isEmpty { onPanesRemoved?(diff.removed) }
        if !releasedTokens.isEmpty { onPaneTokensReleased?(releasedTokens) }
        rebuildViews()
    }

    private func startPage(_ page: PageSurface, loading address: String, in id: PaneID, token: Int) {
        page.delegate = self
        page.start(
            loading: address, in: cwdByLeaf[id], restoring: storedPagesByLeaf[id], token: token, on: machine(),
            images: pageImages)
    }

    private func launching(_ id: PaneID, token: Int, command: String?) -> TerminalSurfaceConfig {
        var launch =
            if let command {
                ShellLaunch.program(command, cwd: cwdByLeaf[id], env: navEnv(token: token), on: machine())
            } else {
                ShellLaunch.shell(cwd: cwdByLeaf[id], env: navEnv(token: token), on: machine())
            }
        launch.backingScale = backingScale
        launchByLeaf[id] = launch
        return launch
    }

    func isMainPane(token: Int) -> Bool { mainLeaf.map { tokenByLeaf[$0] == token } == true }

    // A main pane whose program ended starts as it would fresh, so it matches one a relaunch on this Mac keeps.
    func rerunningMainPane(token: Int, command: String?) -> TerminalSurfaceConfig? {
        guard isMainPane(token: token), let id = mainLeaf, let surfaceID = surfaceIDByLeaf[id] else { return nil }
        let launch = launching(id, token: token, command: command)
        if let command { onProgramLaunched?(surfaceID, command) }
        return launch
    }

    private func rebuildViews() {
        for subview in canvasView.subviews where !dissolvingHosts.contains(where: { $0 === subview }) {
            subview.removeFromSuperview()
        }
        splitViewByID.removeAll(keepingCapacity: true)

        let root: NSView
        if let zoomedLeaf, tree.leafIDs.contains(zoomedLeaf) {
            root = hostView(for: zoomedLeaf)
            root.translatesAutoresizingMaskIntoConstraints = false
        } else {
            root = SplitContainerView(
                node: tree.root,
                register: { [weak self] id, v in self?.splitViewByID[id] = v },
                onDrag: { [weak self] id, _, ratio in self?.moveDivider(of: id, to: ratio) },
                leafView: { [weak self] id in
                    self?.hostView(for: id) ?? NSView()
                })
        }
        canvasView.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: canvasView.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: canvasView.trailingAnchor),
            root.topAnchor.constraint(equalTo: canvasView.topAnchor),
            root.bottomAnchor.constraint(equalTo: canvasView.bottomAnchor),
        ])
        for dissolvingHost in dissolvingHosts { canvasView.addSubview(dissolvingHost) }
        updateFocusBorder()
    }

    private func hostView(for id: PaneID) -> NSView {
        if let cached = hostByLeaf[id] { return cached }
        if let page = registry.page(for: id) { return pageHostView(for: id, page) }
        guard let surface = registry.surface(for: id) else { return NSView() }
        let header = PaneHeader(
            content: headerContent(of: id, surface),
            controls: [.moveToFloat, .splitHorizontal, .splitVertical, .focusMode, .close],
            onControl: { [weak self] control in
                self?.focus(id)
                control.chord.map { self?.onHeaderControl?($0) }
            })
        let host = PanelHostView(
            content: surface.view,
            header: header,
            onFocusRequest: { [weak self] in
                self?.focus(id)
            })
        host.onSizeChange = { [weak self, weak host] in
            guard let self, let host else { return }
            self.refreshHeaderControls(of: id, host)
        }
        header.showNotices(of: surface)
        header.linkState = surface.linkState
        header.sizeOwner = surface.sizeOwner
        PaneMenu.attach(to: header) { [weak self, weak surface] header in
            PaneMenu.groups(
                of: header, lead: [PaneMenu.copyPath(surface?.currentDirectory ?? self?.cwdByLeaf[id])],
                movePane: { [weak self] in self?.movePane(id) })
        }
        host.backgroundOverride = surface.backgroundOverride
        hostByLeaf[id] = host
        refreshHeaderControls(of: id, host)
        refreshFloatControl(of: id, header)
        host.header?.onDrag = { [weak self] phase, point in
            self?.onHeaderDrag?(self?.tokenByLeaf[id], phase, point)
        }
        return host
    }

    private func movePane(_ id: PaneID) {
        focus(id)
        onHeaderControl?(.movePaneTo)
    }

    private func pageHostView(for id: PaneID, _ page: PageSurface) -> NSView {
        let host = PagePanel(
            controls: [.back, .reload, .splitHorizontal, .splitVertical, .focusMode, .close],
            workspace: workspaceFolder, folder: { [weak self] in self?.cwdByLeaf[id] },
            openPages: { [weak self] in self?.openPagesElsewhere?() ?? [] },
            recent: pageHistory, focusOpenPage: { [weak self] in self?.onFocusOpenPage?($0) },
            openRecentPage: { [weak self] in self?.onOpenRecentPage?($0) },
            onControl: { [weak self] control in
                self?.focus(id)
                control.chord.map { self?.onHeaderControl?($0) }
            },
            onAddressBegin: { [weak self] in self?.markFocused(id) },
            onFocusRequest: { [weak self] in self?.focus(id) }
        ).host(for: page, movePane: { [weak self] in self?.movePane(id) })
        host.onSizeChange = { [weak self, weak host] in
            guard let self, let host else { return }
            self.refreshHeaderControls(of: id, host)
        }
        hostByLeaf[id] = host
        refreshHeaderControls(of: id, host)
        host.header?.onDrag = { [weak self] phase, point in
            self?.onHeaderDrag?(self?.tokenByLeaf[id], phase, point)
        }
        return host
    }

    // The address field holds the keyboard, so the pane takes focus without handing it to the page.
    private func markFocused(_ id: PaneID) {
        guard tree.contains(id), tree.focusedLeaf != id else { return }
        tree.focusedLeaf = id
        onTitleChanged?()
        panesHoldFocus = true
        updateFocusBorder()
        onFocusChanged?()
    }

    // A title that is only what the address names gives way to it: the host WebKit falls back to, or a file's name,
    // which leads WebKit's title for an image ("shot.png 644×900 pixels").
    static func pageHeaderContent(_ page: PageSurface, workspace: URL?) -> PaneHeader.Content {
        pageHeaderContent(
            title: page.title, url: page.url, file: page.source, contentType: page.contentType, favicon: page.favicon,
            workspace: workspace)
    }

    static func pageHeaderContent(
        title: String, url: URL?, file: URL?, contentType: String? = nil, favicon: NSImage? = nil, workspace: URL?
    ) -> PaneHeader.Content {
        let address = HeaderAddress.of(url, file: file, workspace: workspace)
        let repeatsName =
            file == nil
            ? title == address.name || title == url?.host(percentEncoded: false) : title.hasPrefix(address.name)
        return PaneHeader.Content(
            process: .forPage(file: file, contentType: contentType, favicon: favicon), name: repeatsName ? "" : title,
            address: address)
    }

    private func headerContent(of id: PaneID, _ surface: TerminalSurface) -> PaneHeader.Content {
        let program = surfaceIDByLeaf[id].map { running($0, surface) } ?? PaneIdentity.running(in: surface)
        return PaneIdentity.header(
            named: recordByLeaf[id]?.name, running: program, directory: surface.currentDirectory ?? cwdByLeaf[id])
    }

    func refreshHeaders() {
        for id in hostByLeaf.keys { refreshHeader(of: id) }
    }

    private func refreshHeader(of id: PaneID) {
        if let page = registry.page(for: id), let header = hostByLeaf[id]?.header {
            PagePanel.refresh(header, showing: page, workspace: workspaceFolder)
            return
        }
        guard let header = hostByLeaf[id]?.header, let surface = registry.surface(for: id) else { return }
        header.content = headerContent(of: id, surface)
        refreshFloatControl(of: id, header)
    }

    func refreshFloatControls() {
        for (id, host) in hostByLeaf { host.header.map { refreshFloatControl(of: id, $0) } }
    }

    // A pane no agent started, or whose parent agent is gone, has no float to move to.
    private func refreshFloatControl(of id: PaneID, _ header: PaneHeader) {
        header.setEnabled(tokenByLeaf[id].map { movesToFloat?($0) == true } ?? false, .moveToFloat)
    }

    var hostsForTesting: [PaneID: PanelHostView] { hostByLeaf }

    /// Sets cursor focus explicitly: the responder chain alone leaves stale blinking cursors after rapid splits.
    private func updateFocusBorder() {
        paintFocusBorder()
        for id in hostByLeaf.keys {
            let focused = panesHoldFocus && (id == tree.focusedLeaf)
            registry.surface(for: id)?.setFocused(focused && focusedSurfaceRendersFocused && holdsKeyFocus)
        }
    }

    // Border only: a drawer toggling re-reports no surface focus, which would cancel libghostty's blink mid-handoff.
    private func paintFocusBorder() {
        let showsBorder = focusBorderIsVisible && (sharesScreen || (zoomedLeaf == nil && tree.leafIDs.count > 1))
        for (id, host) in hostByLeaf {
            host.isFocused = panesHoldFocus && (id == tree.focusedLeaf) && showsBorder
            host.isZoomed = (id == zoomedLeaf)
            refreshHeaderControls(of: id, host)
        }
    }

    /// Stored, because `updateFocusBorder` rewrites the same state on every restructure.
    private var focusedSurfaceRendersFocused = true
    // Separate from `panesHoldFocus`: the window hides the focus border without moving focus.
    private var focusBorderIsVisible = true
    // A sibling window or the sidebar taking the keyboard leaves libghostty holding the pane focused unless this says otherwise.
    private var holdsKeyFocus = true

    func setHoldsKeyFocus(_ holds: Bool) {
        holdsKeyFocus = holds
        updateFocusBorder()
    }

    func setFocusBorderVisible(_ visible: Bool) {
        focusBorderIsVisible = visible
        updateFocusBorder()
    }

    // A lone pane needs no border to say it holds focus; a drawer on screen beside the canvas makes it one of several.
    private var sharesScreen = false

    func setSharesScreen(_ shares: Bool) {
        guard shares != sharesScreen else { return }
        sharesScreen = shares
        paintFocusBorder()
    }

    func setFocusedSurfaceRendersFocused(_ focused: Bool) {
        focusedSurfaceRendersFocused = focused
        updateFocusBorder()
    }

    var panelHosts: [PanelHostView] { Array(hostByLeaf.values) }

    func reapplyChromeLayout() {
        for split in splitViewByID.values { split.setGutter(ChromeMetrics.panelGap) }
        for host in hostByLeaf.values { host.reapplyChromeLayout() }
    }

    func zoomFocusedLeaf() {
        guard zoomedLeaf == nil else { return }
        zoomedLeaf = tree.focusedLeaf
        rebuildIfCollapsing()
        focus(tree.focusedLeaf, announces: false)
        canvasView.layoutSubtreeIfNeeded()
    }

    func unzoom() {
        guard zoomedLeaf != nil else { return }
        zoomedLeaf = nil
        rebuildIfCollapsing()
        focus(tree.focusedLeaf, announces: false)
    }

    private func rebuildIfCollapsing() {
        if tree.leafIDs.count > 1 { reconcileAndRender(endingRemovedBy: .agent) }
    }

    func setPanesFocused(_ on: Bool) {
        panesHoldFocus = on
        updateFocusBorder()
    }

    func focus(_ id: PaneID) { focus(id, announces: true) }

    // `focus()` makes the view first responder, which tells libghostty focused on its own, so the gate runs after it.
    private func focus(_ id: PaneID, announces: Bool) {
        guard tree.contains(id) else { return }
        tree.focusedLeaf = id
        onTitleChanged?()
        panesHoldFocus = true
        switch registry.content(for: id) {
        case .terminal(let surface): surface.focus()
        case .page(let page): page.focus()
        case nil: break
        }
        updateFocusBorder()
        if announces { onFocusChanged?() }
    }

    private func focusFrontmost() { focus(tree.focusedLeaf) }

    func focusActivePane() { focus(tree.focusedLeaf) }

    func leafFrames(in target: NSView) -> [PaneID: CGRect] {
        hostByLeaf.filter { $0.value.isDescendant(of: canvasView) }.mapValues { PaneGeometry.flipped($0, in: target) }
    }

    // By token, so a page and a terminal read alike. Only a mounted host has a frame: in Focus Mode, the zoomed one.
    func paneFrames() -> [Int: CGRect] {
        Dictionary(
            uniqueKeysWithValues: leafFrames(in: canvasView).compactMap { id, frame in
                tokenByLeaf[id].map { ($0, frame) }
            })
    }

    var orderedTokens: [Int] { tree.leafIDs.compactMap { tokenByLeaf[$0] } }

    var focusedLeafID: PaneID { tree.focusedLeaf }

    var focusedSurface: TerminalSurface? { registry.surface(for: tree.focusedLeaf) }

    var mainPaneIndex: Int? {
        get { mainLeaf.flatMap { tree.leafIDs.firstIndex(of: $0) } }
        set {
            let leaves = tree.leafIDs
            mainLeaf = newValue.flatMap { leaves.indices.contains($0) ? leaves[$0] : nil }
        }
    }

    func layout(address: (TerminalSurface) -> String?) -> LayoutDocument.Pane {
        layout(of: tree.root, address: address)
    }

    private func layout(of node: PaneNode, address: (TerminalSurface) -> String?) -> LayoutDocument.Pane {
        switch node {
        case .leaf(let id):
            let surface = registry.surface(for: id)
            return .leaf(
                LayoutDocument.Terminal(
                    cwd: (surface?.currentDirectory ?? cwdByLeaf[id])?.path, terminal: surface.flatMap(address),
                    record: recordByLeaf[id], page: storedPage(of: id)))
        case .split(_, let axis, let ratio, let a, let b):
            return .split(
                axis: axis == .vertical ? .vertical : .horizontal, ratio: ratio,
                a: layout(of: a, address: address), b: layout(of: b, address: address))
        }
    }

    private func storedPage(of id: PaneID) -> LayoutDocument.Page? {
        if let page = registry.page(for: id) { return page.stored(token: tokenByLeaf[id]) }
        guard case .page(let address, let agentID)? = registry.opening(for: id) else { return nil }
        return LayoutDocument.Page(
            url: address, token: tokenByLeaf[id], sessionState: storedPagesByLeaf[id]?.sessionState,
            servedFolders: storedPagesByLeaf[id]?.servedFolders, agentID: agentID,
            agentNavigation: storedPagesByLeaf[id]?.agentNavigation)
    }

    // Another writer's tree: a pane whose address stays keeps its surface, and one that left detaches before it goes.
    // A page has no terminal, so its token matches it, and it keeps the URL it shows here until an agent navigates it.
    func apply(
        _ layout: LayoutDocument.Pane, transit: LayoutTransit? = nil, address: (TerminalSurface) -> String?,
        detach: ([TerminalSurface]) -> Void
    ) {
        applyTree(layout, transit: transit, address: address, detach: detach)
        for stored in layout.terminals.compactMap(\.page) {
            stored.token.flatMap(leafID(token:)).flatMap(registry.page(for:))?.follow(stored)
        }
    }

    private func applyTree(
        _ layout: LayoutDocument.Pane, transit: LayoutTransit? = nil, address: (TerminalSurface) -> String?,
        detach: ([TerminalSurface]) -> Void
    ) {
        let isFilled = tree.leafIDs.allSatisfy { registry.content(for: $0) != nil }
        guard !isFilled || Self.shape(of: layout) != Self.shape(of: self.layout(address: address)) else { return }
        let held = keyFocusInCanvas
        var kept: [String: PaneID] = [:]
        for id in tree.leafIDs.reversed() {
            if let shown = registry.surface(for: id).flatMap(address) { kept[shown] = id }
        }
        var keptPages: [Int: PaneID] = [:]
        for id in tree.leafIDs where registry.page(for: id) != nil { tokenByLeaf[id].map { keptPages[$0] = id } }
        let root = restoredNode(
            layout, fallbackCWD: nil, transit: transit, kept: &kept, keptPages: &keptPages)
        let stays = Set(root.leafIDs)
        let departed = tree.leafIDs.filter { !stays.contains($0) }
        detach(departed.compactMap(registry.surface(for:)))
        var closed = tree
        for id in departed { closed = closed.closing(id) ?? closed }
        tree = PaneTree(
            root: root, focusedLeaf: stays.contains(closed.focusedLeaf) ? closed.focusedLeaf : root.leafIDs[0])
        clearZoomIfLeafGone()
        reconcileAndRender(endingRemovedBy: .agent)
        restoreKeyFocus(held)
    }

    // A page's URL is left out, so a navigation alone never rebuilds the tree.
    private static func shape(of layout: LayoutDocument.Pane) -> LayoutDocument.Pane {
        layout.mapTerminals {
            LayoutDocument.Terminal(
                cwd: nil, terminal: $0.terminal,
                page: $0.page.map { LayoutDocument.Page(url: "", token: $0.token, agentID: $0.agentID) })
        }
    }

    // A leaf whose address `kept`, or whose page token `keptPages`, holds takes that pane. One `transit` holds arrives
    // live, and any other is a new pane.
    private func restoredNode(
        _ pane: LayoutDocument.Pane, fallbackCWD: URL?, transit: LayoutTransit?, kept: inout [String: PaneID],
        keptPages: inout [Int: PaneID]
    ) -> PaneNode {
        switch pane {
        case .leaf(let terminal):
            if let id = terminal.terminal.flatMap({ kept.removeValue(forKey: $0) }) { return .leaf(id) }
            if let page = terminal.page, let token = page.token, let id = keptPages[token],
                registry.page(for: id)?.agentID == page.agentID
            {
                keptPages[token] = nil
                return .leaf(id)
            }
            let id = mintPaneID()
            if let arrived = transit?.take(terminal) {
                take(arrived.moved(toFloat: false), as: id)
                return .leaf(id)
            }
            cwdByLeaf[id] = terminal.cwd.map { URL(fileURLWithPath: $0) } ?? fallbackCWD
            restoredTokenByLeaf[id] = terminal.page?.token ?? terminal.pane
            if let page = terminal.page {
                registry.open(id, as: .page(address: page.url, agentID: page.agentID))
                storedPagesByLeaf[id] = page
                terminal.record.map { $0.apply(to: &recordByLeaf[id, default: PaneRecord()]) }
            }
            return .leaf(id)
        case .split(let axis, let ratio, let a, let b):
            let id = mintSplitID()
            return .split(
                id: id, axis: axis == .vertical ? .vertical : .horizontal, ratio: ratio,
                a: restoredNode(a, fallbackCWD: fallbackCWD, transit: transit, kept: &kept, keptPages: &keptPages),
                b: restoredNode(b, fallbackCWD: fallbackCWD, transit: transit, kept: &kept, keptPages: &keptPages))
        }
    }

    func focusLeaf(_ id: PaneID) { focus(id) }

    // Nil splits the pane's longer side.
    func split(_ axis: SplitAxis?) {
        guard let size = hostByLeaf[tree.focusedLeaf]?.bounds.size else { return }
        let bestFit = PaneFloor.bestFitAxis(
            width: Double(size.width), height: Double(size.height), gap: Double(ChromeMetrics.panelGap))
        guard split(tree.focusedLeaf, axis: axis ?? bestFit, command: nil, focusing: true) != nil else {
            NSSound.beep()
            return
        }
    }

    func split(token: Int, axis: SplitAxis, command: PaneProgram?, cwd: URL?, restoring: Int? = nil) -> Int? {
        guard let leaf = leafID(token: token) else { return nil }
        let held = keyFocusInCanvas
        guard
            let opened = split(
                leaf, axis: axis, command: command, cwd: cwd, restoring: restoring, focusing: false)
        else { return nil }
        restoreKeyFocus(held)
        return tokenByLeaf[opened]
    }

    private func split(
        _ source: PaneID, axis: SplitAxis, newLeafFirst: Bool = false, command: PaneProgram?, cwd: URL? = nil,
        restoring: Int? = nil, page: PageLaunch? = nil, focusing: Bool
    ) -> PaneID? {
        guard let host = hostByLeaf[source], Self.hasRoomToSplit(host, axis) else { return nil }

        let focused = tree.focusedLeaf
        let newLeaf = mintPaneID()
        let newSplit = mintSplitID()
        let inherited = cwd ?? registry.surface(for: source)?.currentDirectory ?? cwdByLeaf[source]
        cwdByLeaf[newLeaf] = removedWorktree()?.relocating(inherited) ?? inherited
        if let command { startupCommandByLeaf[newLeaf] = command }
        if let page {
            registry.open(newLeaf, as: .page(address: page.address, agentID: page.agentID))
            recordByLeaf[newLeaf] = page.record
        }
        restoredTokenByLeaf[newLeaf] = restoring
        tree = tree.splitting(
            source, axis: axis, newLeaf: newLeaf, newSplit: newSplit, newLeafFirst: newLeafFirst)
        if !focusing { tree.focusedLeaf = focused }
        reconcileAndRender(endingRemovedBy: .agent)
        canvasView.layoutSubtreeIfNeeded()
        if focusing { focusActivePane() }
        if !Motion.isReduceMotionEnabled(), let split = splitViewByID[newSplit] {
            split.animateSplitIn(
                newLeafFirst: newLeafFirst, duration: Motion.pageSlideDuration, timing: Motion.landingTiming,
                suspendGrids: { [weak self] suspended in
                    for surface in self?.allSurfaces ?? [] { surface.setSizeSyncSuspended(suspended) }
                })
        }
        return newLeaf
    }

    // Each pane keeps its surface, its header and its token. Nil once the layout changed.
    func rearrange(_ change: PaneRearrangement, focusing: Bool) -> PaneRearrangeRefusal? {
        rearrange(change, around: tree.focusedLeaf, focusing: focusing)
    }

    func rearrange(_ change: PaneRearrangement, token: Int) -> PaneRearrangeRefusal? {
        leafID(token: token).map { rearrange(change, around: $0, focusing: false) } ?? .nothingToChange
    }

    private func rearrange(_ change: PaneRearrangement, around leaf: PaneID, focusing: Bool) -> PaneRearrangeRefusal? {
        guard zoomedLeaf == nil else { return .focusMode }
        canvasView.layoutSubtreeIfNeeded()
        guard
            let next = change.applied(
                to: tree, around: leaf, frames: leafFrames(in: canvasView), newSplit: mintSplitID)
        else { return .nothingToChange }
        return adopt(next, focusing: focusing, moving: leaf)
    }

    // The slot under `point`, in `view`'s coordinates from its top left, and what dropping the pane there does. The
    // layout takes drops inside `area` and fills `room` once the pane has left where it was. A pane outside the
    // layout arrives, or trades places with a pane when it `holdsPlace`, which is never refused for room.
    func drop(
        of token: Int, at point: CGPoint, in view: NSView, within area: CGRect, landingIn room: CGRect,
        holdsPlace: Bool
    ) -> (slot: PaneSlot, drop: PaneDrop)? {
        guard zoomedLeaf == nil else { return nil }
        let leaf = leafID(token: token)
        let frames = leafFrames(in: view)
        guard
            let slot = tree.slot(
                at: point, dragging: leaf, holdsPlace: holdsPlace, frames: frames, in: area,
                reach: Double(Self.dropReach))
        else { return nil }
        if case .swap(let other) = slot, leaf == nil { return frames[other].map { (slot, .lands($0)) } }
        return tree.drop(leaf ?? PaneID(nextID), at: slot, in: room, gap: Double(ChromeMetrics.panelGap)).map {
            (slot, $0)
        }
    }

    func dropAreas(in view: NSView, layout: CGRect) -> PaneDropAreas {
        PaneDropAreas(layout: layout, frames: leafFrames(in: view), tree: tree)
    }

    func frame(of token: Int, in view: NSView) -> CGRect? { leafID(token: token).flatMap { leafFrames(in: view)[$0] } }

    func token(tradingPlacesAt slot: PaneSlot) -> Int? {
        guard case .swap(let pane) = slot else { return nil }
        return tokenByLeaf[pane]
    }

    static let dropReach = ChromeMetrics.Spacing.s20

    func headerContent(of leaf: PaneID) -> PaneHeader.Content? { hostByLeaf[leaf]?.header?.content }

    func headerContent(token: Int) -> PaneHeader.Content? { leafID(token: token).flatMap(headerContent) }

    // Nil once the layout changed. `focusing` gives the pane the keyboard where it lands, as a person's move does.
    func place(token: Int, at slot: PaneSlot, focusing: Bool) -> PaneRearrangeRefusal? {
        guard zoomedLeaf == nil else { return .focusMode }
        canvasView.layoutSubtreeIfNeeded()
        guard let leaf = leafID(token: token),
            tree.drop(leaf, at: slot, in: canvasView.bounds, gap: Double(ChromeMetrics.panelGap)) != nil,
            var next = tree.placing(leaf, at: slot, newSplit: mintSplitID)
        else { return .nothingToChange }
        if focusing { next.focusedLeaf = leaf }
        return adopt(next, focusing: focusing, moving: leaf)
    }

    func slot(beside token: Int, _ side: Direction) -> PaneSlot? {
        leafID(token: token).map { .edge(of: $0, side) }
    }

    func slot(swapping token: Int) -> PaneSlot? {
        leafID(token: token).map { .swap(with: $0) }
    }

    func slot(between first: Int, and second: Int, for moving: Int) -> PaneSlot? {
        guard let a = leafID(token: first), let b = leafID(token: second) else { return nil }
        return tree.divider(between: a, and: b, placing: leafID(token: moving)).map(PaneSlot.divider)
    }

    private func adopt(_ next: PaneTree, focusing: Bool, moving: PaneID) -> PaneRearrangeRefusal? {
        guard
            next.root.keepsFloors(
                in: canvasView.bounds.size, gap: Double(ChromeMetrics.panelGap), replacing: tree.root)
        else { return .tooSmall }
        let held = keyFocusInCanvas
        let flight = capturePaneFlight(moving: moving)
        tree = next
        reconcileAndRender(endingRemovedBy: .agent)
        canvasView.layoutSubtreeIfNeeded()
        if let flight { flight.play(in: canvasView, to: flightTiles) }
        if focusing { focusActivePane() } else { restoreKeyFocus(held) }
        return nil
    }

    var flightTiles: [Int: NSView] {
        hostByLeaf.reduce(into: [:]) { tiles, entry in
            guard let token = tokenByLeaf[entry.key] else { return }
            if let slot = entry.value.superview as? SplitContainerView {
                tiles[token] = slot
            } else if entry.value.superview === canvasView {
                tiles[token] = entry.value
            }
        }
    }

    private func capturePaneFlight(moving: PaneID) -> PaneFlightCapture? {
        guard let token = tokenByLeaf[moving] else { return nil }
        return PaneFlightCapture(in: canvasView, from: flightTiles, moving: token)
    }

    func release(token: Int) -> PaneInTransit? {
        let held = keyFocusInCanvas
        guard let leaf = leafID(token: token), let pane = lift(leaf) else { return nil }
        guard let next = tree.closing(leaf) else { return pane }
        tree = next
        clearZoomIfLeafGone()
        reconcileAndRender(endingRemovedBy: .agent)
        onPanesRemoved?([leaf])
        restoreKeyFocus(held)
        return pane
    }

    // The leaf stays, so every split and ratio does.
    func exchange(token: Int, for arriving: PaneInTransit) -> PaneInTransit? {
        let held = keyFocusInCanvas
        guard let leaf = leafID(token: token), let pane = lift(leaf) else { return nil }
        take(arriving, as: leaf)
        rebuildViews()
        restoreKeyFocus(held)
        if leaf == tree.focusedLeaf { onTitleChanged?() }
        onLayoutChanged?()
        return pane
    }

    // The leaf stays and starts a new shell in `cwd`, so the tab outlives its last pane.
    func release(token: Int, startingShellIn cwd: URL?) -> PaneInTransit? {
        let held = keyFocusInCanvas
        guard let leaf = leafID(token: token), let pane = lift(leaf) else { return nil }
        cwdByLeaf[leaf] = cwd
        reconcileAndRender(endingRemovedBy: .agent)
        canvasView.layoutSubtreeIfNeeded()
        restoreKeyFocus(held)
        if leaf == tree.focusedLeaf { onTitleChanged?() }
        onLayoutChanged?()
        return pane
    }

    private func lift(_ leaf: PaneID) -> PaneInTransit? {
        guard let token = tokenByLeaf[leaf], let content = registry.release(leaf) else { return nil }
        content.terminal?.setSizeSyncSuspended(false)
        let pane = PaneInTransit(
            content: content, token: token, surfaceID: surfaceIDByLeaf.removeValue(forKey: leaf),
            cwd: content.terminal?.currentDirectory ?? cwdByLeaf[leaf], record: recordByLeaf[leaf] ?? PaneRecord(),
            launch: launchByLeaf[leaf])
        tokenByLeaf[leaf] = nil
        cwdByLeaf[leaf] = nil
        hostByLeaf[leaf] = nil
        launchByLeaf[leaf] = nil
        recordByLeaf[leaf] = nil
        if mainLeaf == leaf { mainLeaf = nil }
        return pane
    }

    func hasRoomForArrival(in size: NSSize? = nil, at slot: PaneSlot = .rootEnd) -> Bool {
        placing(mintPaneID(), at: slot, in: size) != nil
    }

    func receive(_ pane: PaneInTransit, at slot: PaneSlot = .rootEnd) -> Bool {
        let leaf = mintPaneID()
        guard let next = placing(leaf, at: slot) else { return false }
        let held = keyFocusInCanvas
        take(pane, as: leaf)
        tree = next
        reconcileAndRender(endingRemovedBy: .agent)
        canvasView.layoutSubtreeIfNeeded()
        restoreKeyFocus(held)
        return true
    }

    private func placing(_ leaf: PaneID, at slot: PaneSlot, in size: NSSize? = nil) -> PaneTree? {
        guard zoomedLeaf == nil else { return nil }
        canvasView.layoutSubtreeIfNeeded()
        guard let next = tree.placing(leaf, at: slot, newSplit: mintSplitID),
            next.root.keepsFloors(
                in: size ?? canvasView.bounds.size, gap: Double(ChromeMetrics.panelGap), replacing: tree.root)
        else { return nil }
        return next
    }

    private func take(_ pane: PaneInTransit, as leaf: PaneID) {
        registry.adopt(pane.content, as: leaf)
        routeNav(of: pane.token, to: leaf)
        surfaceIDByLeaf[leaf] = pane.surfaceID
        cwdByLeaf[leaf] = pane.cwd
        recordByLeaf[leaf] = pane.record
        launchByLeaf[leaf] = pane.launch
        switch pane.content {
        case .terminal(let surface): surface.delegate = self
        case .page(let page): page.delegate = self
        }
    }

    // How far the canvas can shrink before a pane meets its floor, negative where a pane is already under it. Nil
    // until the canvas is laid out, since an empty canvas says nothing about the room around it.
    var roomAboveFloors: NSSize? {
        guard !canvasView.bounds.isEmpty else { return nil }
        let gap = Double(ChromeMetrics.panelGap)
        return NSSize(
            width: canvasView.bounds.width - tree.root.minimumExtent(on: .vertical, gap: gap),
            height: canvasView.bounds.height - tree.root.minimumExtent(on: .horizontal, gap: gap))
    }

    func hasRoomToSplit(token: Int, axis: SplitAxis) -> Bool {
        guard let host = leafID(token: token).flatMap({ hostByLeaf[$0] }) else { return false }
        return Self.hasRoomToSplit(host, axis)
    }

    private static func hasRoomToSplit(_ host: PanelHostView, _ axis: SplitAxis) -> Bool {
        let size = host.bounds.size
        return PaneFloor.hasRoomToSplit(
            width: Double(size.width), height: Double(size.height), on: axis, gap: Double(ChromeMetrics.panelGap))
    }

    private func refreshHeaderControls(of id: PaneID, _ host: PanelHostView) {
        guard let header = host.header else { return }
        header.setEnabled(zoomedLeaf != nil || canEnterFocusMode, .focusMode)
        header.setEnabled(zoomedLeaf == nil && Self.hasRoomToSplit(host, .vertical), .splitVertical)
        header.setEnabled(zoomedLeaf == nil && Self.hasRoomToSplit(host, .horizontal), .splitHorizontal)
    }

    // A rebuild takes the canvas's views out of the window, which drops a pane's first responder.
    private var keyFocusInCanvas: CanvasKeyFocus? {
        CanvasKeyFocus(in: canvasView, headers: hostByLeaf.values.compactMap(\.header))
    }

    private func restoreKeyFocus(_ held: CanvasKeyFocus?) {
        guard let held, !held.restoreField(in: canvasView) else { return }
        focusActivePane()
    }

    func contains(token: Int) -> Bool { leafID(token: token) != nil }

    private func leafID(token: Int) -> PaneID? { tokenByLeaf.first { $0.value == token }?.key }

    func updateRecord(token: Int, _ change: (inout PaneRecord) -> Void) {
        guard let leaf = leafID(token: token) else { return }
        change(&recordByLeaf[leaf, default: PaneRecord()])
    }

    func resize(_ direction: Direction) {
        let axis: SplitAxis = (direction == .left || direction == .right) ? .vertical : .horizontal
        let positive = (direction == .right || direction == .down)
        let step = positive ? Self.resizeStep : -Self.resizeStep
        guard zoomedLeaf == nil, let split = tree.edgeSplitID(for: tree.focusedLeaf, axis: axis, positive: positive),
            let shown = shownSplit(split), moveDivider(of: split, to: shown.ratio + step)
        else {
            NSSound.beep()
            return
        }
    }

    // A size under the pane's floor gives it the floor, and takes no room from the pane past it. False when the pane has
    // no split on that axis.
    func resize(token: Int, axis: SplitAxis, to size: PaneExtent) -> Bool {
        guard zoomedLeaf == nil, !canvasView.bounds.isEmpty, let leaf = leafID(token: token),
            let (split, onSideA) = tree.enclosingSplit(of: leaf, axis: axis)
        else { return false }
        guard let shown = shownSplit(split) else { return true }
        let canvas = Double(axis == .vertical ? canvasView.bounds.width : canvasView.bounds.height)
        let span =
            switch size {
            case .fraction(let fraction): fraction * canvas
            case .points(let points): points
            }
        let least = onSideA ? shown.leastA : shown.leastB
        let side = (max(span, least) + Double(ChromeMetrics.panelGap) / 2) / shown.extent
        moveDivider(of: split, to: onSideA ? side : 1 - side)
        return true
    }

    // Lays out before returning, so the next drag event measures the pointer in a container that has already moved.
    @discardableResult
    private func moveDivider(of split: SplitID, to ratio: Double) -> Bool {
        (canvasView.window as? HostWindow)?.paneFlights.cancel(in: canvasView)
        guard
            let moved = tree.movingDivider(
                of: split, to: ratio, gap: Double(ChromeMetrics.panelGap), extentOf: drawnExtent)
        else { return false }
        let before = tree
        tree = moved
        for (id, container) in splitViewByID {
            guard let next = moved.ratio(of: id), next != before.ratio(of: id) else { continue }
            container.setRatio(next)
        }
        canvasView.layoutSubtreeIfNeeded()
        return true
    }

    private func shownSplit(_ split: SplitID) -> ShownSplit? {
        tree.shownSplit(split, gap: Double(ChromeMetrics.panelGap), extentOf: drawnExtent)
    }

    private func drawnExtent(of split: SplitID) -> Double? {
        (splitViewByID[split]?.extent).map(Double.init)
    }

    @discardableResult
    func closeFocused() -> Bool { close(tree.focusedLeaf, by: .user) { $0.focusActivePane() } }

    @discardableResult
    func close(token: Int, by closer: TerminalCloser) -> Bool {
        guard let leaf = leafID(token: token) else { return false }
        let held = keyFocusInCanvas
        return close(leaf, by: closer) { $0.restoreKeyFocus(held) }
    }

    private func close(_ leaf: PaneID, by closer: TerminalCloser, refocus: (PaneCanvasController) -> Void) -> Bool {
        guard let next = tree.closing(leaf) else { return false }
        let closing = captureDyingPane(leaf)
        tree = next
        clearZoomIfLeafGone()
        reconcileAndRender(endingRemovedBy: closer)
        refocus(self)
        dissolveClosedPane(closing)
        return true
    }

    private func captureDyingPane(_ id: PaneID) -> (host: PanelHostView, frame: CGRect)? {
        guard let host = hostByLeaf[id], canvasView.window != nil else { return nil }
        return (host, host.convert(host.bounds, to: canvasView))
    }

    private func dissolveClosedPane(_ closing: (host: PanelHostView, frame: CGRect)?) {
        guard let (host, frame) = closing else { return }
        host.removeFromSuperview()
        guard !Motion.isReduceMotionEnabled() else { return }
        host.isHitTransparent = true
        host.translatesAutoresizingMaskIntoConstraints = true
        host.frame = frame
        canvasView.addSubview(host)
        dissolvingHosts.append(host)
        Motion.springScaleFade(host, appearing: false) { [weak self] in
            host.removeFromSuperview()
            self?.dissolvingHosts.removeAll { $0 === host }
        }
    }

    func shutdown(by closer: TerminalCloser, keepingPageImages: Bool = false) {
        for id in registry.ids where !keepingPageImages && registry.page(for: id) != nil {
            tokenByLeaf[id].map(discardImage(of:))
        }
        registry.endAll(by: closer)
        if !surfaceIDByLeaf.isEmpty { onSurfacesReleased?(Array(surfaceIDByLeaf.values)) }
        surfaceIDByLeaf.removeAll()
        let releasedTokens = Array(tokenByLeaf.values)
        for token in releasedTokens { NavRegistry.shared.unregister(token: token) }
        tokenByLeaf.removeAll()
        if !releasedTokens.isEmpty { onPaneTokensReleased?(releasedTokens) }
        for subview in canvasView.subviews { subview.removeFromSuperview() }
        hostByLeaf.removeAll()
    }
}

extension PaneCanvasController: TerminalSurfaceDelegate {
    func surface(_ s: TerminalSurface, scrollPositionDidChange position: TerminalScrollPosition) {
        onSurfaceEvent?(s, .scrollPosition(position))
    }
    func surfaceSelectionDidChange(_ s: TerminalSurface) {
        onSurfaceEvent?(s, .selectionChanged)
    }
    func surface(_ s: TerminalSurface, searchTotalDidChange total: Int?) {
        onSurfaceEvent?(s, .search(.total(total)))
    }
    func surface(_ s: TerminalSurface, searchSelectionDidChange index: Int?, start: TerminalGridMark?) {
        onSurfaceEvent?(s, .search(.selected(index, start: start)))
    }
    func surfaceDidEndSearch(_ s: TerminalSurface) {
        onSurfaceEvent?(s, .search(.ended))
    }
    func surface(_ s: TerminalSurface, wantsSearchWithNeedle needle: String) {
        onSurfaceEvent?(s, .search(.wanted(needle: needle)))
    }
    func surface(_ s: TerminalSurface, cwdDidChange url: URL) {
        guard let id = leafID(of: s) else { return }
        cwdByLeaf[id] = url
        refreshHeader(of: id)
        onLayoutChanged?()
        if id == tree.focusedLeaf { onTitleChanged?() }
    }
    func surface(_ s: TerminalSurface, titleDidChange title: String) {
        surfaceID(of: s).map { onTitle?($0, title) }
        guard let id = leafID(of: s), id == tree.focusedLeaf else { return }
        onTitleChanged?()
    }
    func surfaceWantsFocus(_ s: TerminalSurface) {
        guard let id = leafID(of: s) else { return }
        focus(id)
    }
    func surface(_ s: TerminalSurface, didPostNotification n: TerminalNotification) {
        guard let id = surfaceID(of: s) else { return }
        onNotification?(id, n)
    }
    func surface(_ s: TerminalSurface, commandDidFinish result: TerminalCommandResult) {
        if let id = surfaceID(of: s) { onCommandFinished?(id, result) }
    }
    func surface(_ s: TerminalSurface, progressDidChange p: TerminalProgress?) {
        guard let id = surfaceID(of: s) else { return }
        onProgress?(id, p)
    }
    func surface(_ s: TerminalSurface, programStatusDidChange status: TerminalProgramStatus?) {
        guard let id = surfaceID(of: s) else { return }
        onProgramStatus?(id, status)
    }
    func surface(_ s: TerminalSurface, backgroundDidChange color: TerminalColor) {
        guard let id = leafID(of: s) else { return }
        hostByLeaf[id]?.backgroundOverride = color
    }
    func surface(_ s: TerminalSurface, linkStateDidChange state: TerminalLinkState) {
        guard let id = leafID(of: s) else { return }
        hostByLeaf[id]?.header?.linkState = state
    }
    func surface(_ s: TerminalSurface, sizeOwnerDidChange owner: TerminalSizeOwner?) {
        guard let id = leafID(of: s) else { return }
        hostByLeaf[id]?.header?.sizeOwner = owner
    }
    func surface(_ s: TerminalSurface, hoveredLinkDidChange url: String?) {
        guard let id = leafID(of: s), let host = hostByLeaf[id] else { return }
        LinkPreviewPresenter.shared.update(url, near: host)
    }
    func surface(_ s: TerminalSurface, wantsToOpenRemoteFile link: RemoteFileLink) {
        onSurfaceEvent?(s, .openRemoteFile(link))
    }
    func surface(_ s: TerminalSurface, wantsToOpenRemotePage link: RemoteWebLink) {
        onSurfaceEvent?(s, .openRemotePage(link))
    }
    func surface(_ s: TerminalSurface, heldLink link: HeldLink) {
        onSurfaceEvent?(s, .heldLink(link))
    }
    func surface(_ s: TerminalSurface, wantsMenuAt point: CGPoint, link: TerminalLink?) {
        onSurfaceEvent?(s, .menuWanted(at: point, link: link))
    }
    func surface(_ s: TerminalSurface, reattachedWithLabels labels: [String: String]) -> [String: String] {
        guard let id = leafID(of: s) else { return [:] }
        let saved = recordByLeaf[id].flatMap { LayoutDocument.Record($0) }
        var record = recordByLeaf[id] ?? PaneRecord()
        let unlabeled = record.load(labels)
        recordByLeaf[id] = record
        surfaceIDByLeaf[id].map { onSurfaceEvent?(s, .recordLoaded($0, record)) }
        if LayoutDocument.Record(record) != saved { onLayoutChanged?() }
        return unlabeled
    }
    func surfaceDidExit(_ s: TerminalSurface, code: Int32?) {
        guard let id = leafID(of: s) else { return }
        onSurfaceExited?(s)
        closePane(id, by: .agent)
    }

    func surfaceDidFailToStart(_ s: TerminalSurface) {
        guard let id = leafID(of: s) else { return }
        onSurfaceStartFailed?(
            { [weak self] in self?.retryStart(id) },
            { [weak self] in self?.closePane(id, by: .user) })
    }

    private func closePane(_ id: PaneID, by closer: TerminalCloser) {
        guard let next = tree.closing(id) else {
            onLastPaneClosed?(closer)
            return
        }
        let closing = captureDyingPane(id)
        tree = next
        clearZoomIfLeafGone()
        reconcileAndRender(endingRemovedBy: closer)
        dissolveClosedPane(closing)
        if !isCovered() { registry.surface(for: tree.focusedLeaf)?.focus() }
    }

    private func retryStart(_ id: PaneID) {
        guard let surface = registry.surface(for: id), let surfaceID = surfaceIDByLeaf[id],
            let launch = launchByLeaf[id]
        else { return }
        startSurface(surface, surfaceID, launch, recordByLeaf[id]?.serverLabels ?? [:])
    }

    private func leafID(of surface: TerminalSurface) -> PaneID? { registry.leaf(showing: surface) }

    private func surfaceID(of surface: TerminalSurface) -> SurfaceID? {
        leafID(of: surface).flatMap { surfaceIDByLeaf[$0] }
    }

    var focusedSurfaceID: SurfaceID? { surfaceIDByLeaf[tree.focusedLeaf] }

    var liveSurfaceIDs: [SurfaceID] { tree.leafIDs.compactMap { surfaceIDByLeaf[$0] } }

    var paneHandles: [PaneHandle] {
        tree.leafIDs.compactMap { id in
            guard let token = tokenByLeaf[id], let surfaceID = surfaceIDByLeaf[id],
                let surface = registry.surface(for: id)
            else { return nil }
            return PaneHandle(
                token: token, content: .terminal(surface), location: .tree, surfaceID: surfaceID,
                cwd: surface.currentDirectory ?? cwdByLeaf[id], record: recordByLeaf[id] ?? PaneRecord())
        }
    }

    // A page in a tab never shown holds only its address until the tab mounts.
    var focusesPage: Bool {
        if case .page? = registry.opening(for: tree.focusedLeaf) { return true }
        return registry.page(for: tree.focusedLeaf) != nil
    }

    var focusedPageHeader: PaneHeader? {
        registry.page(for: tree.focusedLeaf).flatMap { _ in hostByLeaf[tree.focusedLeaf]?.header }
    }

    // A page not yet mounted has only its address, read by its shape since a tab chip may not touch the disk.
    var focusedPageChip: ProcessIcon? {
        let id = tree.focusedLeaf
        if let page = registry.page(for: id) {
            return .forPage(file: page.source, contentType: page.contentType, favicon: page.favicon)
        }
        guard case .page(let address, _)? = registry.opening(for: id) else { return nil }
        let typed = (address as NSString).expandingTildeInPath
        let named = try? PageAddress.page(from: typed, folder: cwdByLeaf[id], local: false)
        return .forPage(file: named.flatMap { $0.isFileURL ? $0 : nil }, contentType: nil)
    }

    var pageHandles: [PaneHandle] {
        tree.leafIDs.compactMap { id in
            guard let token = tokenByLeaf[id], let page = registry.page(for: id) else { return nil }
            return PaneHandle(
                token: token, content: .page(page), location: .tree, record: recordByLeaf[id] ?? PaneRecord())
        }
    }

    func openPage(_ page: PageLaunch, beside token: Int, toward side: Direction, cwd: URL?) -> Int? {
        guard let leaf = leafID(token: token) else { return nil }
        let held = keyFocusInCanvas
        let axis: SplitAxis = side == .left || side == .right ? .vertical : .horizontal
        guard
            let opened = split(
                leaf, axis: axis, newLeafFirst: side == .left || side == .up, command: nil, cwd: cwd, page: page,
                focusing: false)
        else { return nil }
        restoreKeyFocus(held)
        return tokenByLeaf[opened]
    }

    func focus(token: Int) { leafID(token: token).map { focus($0) } }

    func editAddress(ofPage token: Int) {
        guard let leaf = leafID(token: token), registry.page(for: leaf) != nil else { return }
        hostByLeaf[leaf]?.header?.editAddress()
    }

    private func leafID(of surface: SurfaceID) -> PaneID? {
        surfaceIDByLeaf.first { $0.value == surface }?.key
    }

    func surface(_ id: SurfaceID) -> TerminalSurface? {
        leafID(of: id).flatMap { registry.surface(for: $0) }
    }

    func focus(surface id: SurfaceID) {
        leafID(of: id).map { focus($0) }
    }
}

extension PaneCanvasController: PageSurfaceDelegate {
    func pageDidChange(_ page: PageSurface) {
        PageFailureView.reflect(page)
        pageHistory.record(page)
        guard let id = registry.leaf(showing: page) else { return }
        refreshHeader(of: id)
        if id == tree.focusedLeaf { onTitleChanged?() }
        onLayoutChanged?()
    }

    func pageWantsFocus(_ page: PageSurface) {
        guard let id = registry.leaf(showing: page), id != tree.focusedLeaf else { return }
        focus(id)
    }

    func page(_ page: PageSurface, confirmDownload name: String, from site: String, answer: @escaping (Bool) -> Void) {
        guard let onConfirmPageDownload else { return answer(false) }
        onConfirmPageDownload(
            ConfirmPrompt(
                title: "Download File", body: .message("Save \(name) from \(site) to Downloads?"),
                confirmLabel: "Download", confirmVariant: .primary), answer)
    }

    func page(_ page: PageSurface, ended download: PageDownloads.Item) {
        onRequestToast?(Self.downloadEndedToast(download))
    }

    func page(_ page: PageSurface, open url: URL, in destination: PageLinkDestination) {
        switch destination {
        case .newTab: onOpenLinkInNewTab?(url)
        case .newPaneRight:
            if refusesSplit() { return }
            guard pageCanOpenBeside(page), let token = registry.leaf(showing: page).flatMap({ tokenByLeaf[$0] }),
                let opened = openPage(.init(address: url.absoluteString), beside: token, toward: .right, cwd: nil)
            else { return NSSound.beep() }
            focus(token: opened)
        }
    }

    func pageCanOpenBeside(_ page: PageSurface) -> Bool {
        guard !isZoomed, let host = registry.leaf(showing: page).flatMap({ hostByLeaf[$0] }) else { return false }
        return Self.hasRoomToSplit(host, .vertical)
    }

    static func downloadEndedToast(_ download: PageDownloads.Item) -> ToastContent {
        let name = download.file.lastPathComponent
        let folder = download.file.deletingLastPathComponent().lastPathComponent
        return switch download.state {
        case .failed(let reason):
            ToastContent(variant: .warning, title: "Download Failed", message: "\(name) did not download. \(reason)")
        case .done, .inProgress:
            ToastContent(variant: .positive, title: "Download Saved", message: "\(name) is in \(folder).")
        }
    }

    func pageDidFinishLoad(_ page: PageSurface) {
        guard let id = registry.leaf(showing: page), let token = tokenByLeaf[id] else { return }
        keepImage(of: page, for: token)
    }

    func page(_ page: PageSurface, didSendMessage json: String) async -> String? {
        guard let onPageMessage else { return "This page has no parent pane." }
        return await onPageMessage(page, json)
    }

    func keepImage(of page: PageSurface, for token: Int) {
        let store = pageImages
        Task { await store.keepImage(for: token, drawing: { await page.drawnImage() }) }
    }

    func discardImage(of token: Int) {
        let store = pageImages
        Task { await store.discard(token) }
    }
}
