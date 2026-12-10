import AppKit
import AppLog
import ControlProtocol
import LayoutKit
import PaneKit
import TerminalKit

final class PaneCanvasController: NSObject {
    let canvasView = NSView()

    private var tree: PaneTree { didSet { onLayoutChanged?() } }
    private let registry: PaneSurfaceRegistry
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
    private var exitHold = LaunchedExitHold<PaneID>()
    private let workspaceEnv: [String: String]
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

    private let isToolFloatOpen: () -> Bool

    private static let minSplitExtent: CGFloat = 240
    private static let resizeStep: Double = 0.04
    private static let minSplitRatio: Double = 0.12

    /// Fires only when the last shell exits on its own; a ⌘W goes through `closeFocused()`.
    var onLastPaneClosed: (() -> Void)?

    var onPanesRemoved: (([PaneID]) -> Void)?

    var onLaunchedPaneExited: ((LaunchedPaneExit) -> Void)?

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

    var onHeaderControl: ((KeyInterceptor.ReservedChord) -> Void)?

    var running: (SurfaceID, TerminalSurface) -> PaneIdentity.Running = { PaneIdentity.running(in: $1) }

    var onSurfaceStartFailed: ((_ retry: @escaping () -> Void, _ close: @escaping () -> Void) -> Void)?

    private func clearZoomIfLeafGone() {
        if let z = zoomedLeaf, !tree.leafIDs.contains(z) {
            zoomedLeaf = nil
            onZoomEnded?()
        }
    }

    var removedWorktree: () -> WorktreeOrigin? = { nil }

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
        let surface = registry.surface(for: tree.focusedLeaf)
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
        backingScale: CGFloat? = nil,
        isToolFloatOpen: @escaping () -> Bool = { false },
        machine: @escaping () -> ShellMachine = { .thisMac },
        makeSurface: @escaping () -> TerminalSurface = TerminalSurfaceFactory.make,
        startSurface: @escaping SurfaceStart = startSurfaceNow
    ) {
        let firstLeaf = PaneID(1)
        self.machine = machine
        self.startSurface = startSurface
        self.tree = PaneTree(singleLeaf: firstLeaf)
        self.registry = PaneSurfaceRegistry(makeSurface: makeSurface)
        self.workspaceEnv = env
        self.backingScale = backingScale
        self.isToolFloatOpen = isToolFloatOpen
        super.init()
        nextID = 2
        if let layout {
            nextID = 1
            cwdByLeaf = [:]
            var kept: [String: PaneID] = [:]
            let root = restoredNode(layout, fallbackCWD: initialCWD, kept: &kept)
            let leaves = root.leafIDs
            tree = PaneTree(root: root, focusedLeaf: leaves[min(max(focusedPane, 0), leaves.count - 1)])
        } else if let initialCWD {
            cwdByLeaf[firstLeaf] = initialCWD
        }
        let leaves = tree.leafIDs
        if let mainPane, leaves.indices.contains(mainPane), initialCommand != nil || layout != nil {
            mainLeaf = leaves[mainPane]
            startupCommandByLeaf[leaves[mainPane]] = initialCommand
        }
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
        tokenByLeaf[id] = token
        NavRegistry.shared.register(token: token) { [weak self] dir in
            guard let self, self.focusedPaneToken == token else { return }
            self.onSocketFocus?(dir)
        }
        return token
    }

    private func navEnv(token: Int) -> [String: String] {
        PaneEnvironment.variables(base: workspaceEnv, token: token)
    }

    func start() {
        reconcileAndRender()
        focusFrontmost()
    }

    private func reconcileAndRender() {
        let diff = paneDiff(from: Array(registry.ids), to: tree.leafIDs)
        let created = registry.apply(diff)
        var registered: [(SurfaceID, PaneID)] = []
        for (id, surface) in created {
            surface.delegate = self
            let surfaceID = SurfaceIDs.mint()
            surfaceIDByLeaf[id] = surfaceID
            registered.append((surfaceID, id))
            let token = registerNavToken(for: id)
            var launch: TerminalSurfaceConfig
            let launchedCommand = startupCommandByLeaf.removeValue(forKey: id)
            if let program = launchedCommand {
                if program.record != PaneRecord() { recordByLeaf[id] = program.record }
                launch = ShellLaunch.program(
                    program.command, cwd: cwdByLeaf[id], env: navEnv(token: token),
                    exitClosesPane: program.exitClosesPane, marksExit: program.marksExit, on: machine())
                if program.exitClosesPane { exitHold.watch(id) }
            } else {
                launch = ShellLaunch.shell(cwd: cwdByLeaf[id], env: navEnv(token: token), on: machine())
            }
            launch.backingScale = backingScale
            launchByLeaf[id] = launch
            startSurface(surface, surfaceID, launch, recordByLeaf[id]?.serverLabels ?? [:])
            if let program = launchedCommand { onProgramLaunched?(surfaceID, program.command) }
            Log.info("surface started (pane \(id))", category: .surface)
        }
        var released: [SurfaceID] = []
        var releasedTokens: [Int] = []
        for id in diff.removed {
            Log.info("surface stopped (pane \(id))", category: .surface)
            cwdByLeaf[id] = nil
            hostByLeaf[id] = nil
            launchByLeaf[id] = nil
            recordByLeaf[id] = nil
            exitHold.forget(id)
            if let surfaceID = surfaceIDByLeaf.removeValue(forKey: id) { released.append(surfaceID) }
            if let token = tokenByLeaf.removeValue(forKey: id) {
                NavRegistry.shared.unregister(token: token)
                releasedTokens.append(token)
            }
        }
        if !registered.isEmpty { onSurfacesRegistered?(registered.map(\.0)) }
        if !released.isEmpty { onSurfacesReleased?(released) }
        if !diff.removed.isEmpty { onPanesRemoved?(diff.removed) }
        if !releasedTokens.isEmpty { onPaneTokensReleased?(releasedTokens) }
        rebuildViews()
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
                onDrag: { [weak self] id, axis, ratio in self?.applyRatio(ratio, to: id, axis: axis) },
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
        guard let surface = registry.surface(for: id) else { return NSView() }
        let header = PaneHeader(
            content: headerContent(of: id, surface),
            controls: [.splitHorizontal, .splitVertical, .focusMode, .close],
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
        header.linkState = surface.linkState
        hostByLeaf[id] = host
        refreshHeaderControls(of: id, host)
        return host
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
        guard let header = hostByLeaf[id]?.header, let surface = registry.surface(for: id) else { return }
        header.content = headerContent(of: id, surface)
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
            host.isActive = panesHoldFocus && (id == tree.focusedLeaf)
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

    func zoomFocusedLeaf(resizesCanvas: Bool = false) {
        guard zoomedLeaf == nil else { return }
        zoomedLeaf = tree.focusedLeaf
        rebuildIfCollapsing()
        focus(tree.focusedLeaf, announces: false)
        popZoomTransition(resizesCanvas: resizesCanvas, growing: true)
    }

    func unzoom(resizesCanvas: Bool = false, animated: Bool = true) {
        guard zoomedLeaf != nil else { return }
        zoomedLeaf = nil
        rebuildIfCollapsing()
        focus(tree.focusedLeaf, announces: false)
        if animated { popZoomTransition(resizesCanvas: resizesCanvas, growing: false) }
    }

    private func rebuildIfCollapsing() {
        if tree.leafIDs.count > 1 { reconcileAndRender() }
    }

    private func popZoomTransition(resizesCanvas: Bool, growing: Bool) {
        guard resizesCanvas || tree.leafIDs.count > 1, let root = canvasView.subviews.first else { return }
        canvasView.layoutSubtreeIfNeeded()
        Motion.zoomPop(root, growing: growing)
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
        registry.surface(for: id)?.focus()
        updateFocusBorder()
        if announces { onFocusChanged?() }
    }

    private func focusFrontmost() { focus(tree.focusedLeaf) }

    func focusActivePane() { focus(tree.focusedLeaf) }

    func leafFrames(in target: NSView) -> [PaneID: CGRect] {
        let h = target.bounds.height
        var frames: [PaneID: CGRect] = [:]
        for (id, host) in hostByLeaf {
            let f = host.convert(host.bounds, to: target)
            frames[id] = CGRect(x: f.minX, y: h - f.maxY, width: f.width, height: f.height)
        }
        return frames
    }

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
                    record: recordByLeaf[id]))
        case .split(_, let axis, let ratio, let a, let b):
            return .split(
                axis: axis == .vertical ? .vertical : .horizontal, ratio: ratio,
                a: layout(of: a, address: address), b: layout(of: b, address: address))
        }
    }

    // Another writer's tree: a pane whose address stays keeps its surface, and one that left detaches before it goes.
    func apply(
        _ layout: LayoutDocument.Pane, address: (TerminalSurface) -> String?, detach: ([TerminalSurface]) -> Void
    ) {
        guard Self.shape(of: layout) != Self.shape(of: self.layout(address: address)) else { return }
        let keepsKeyFocus = holdsKeyFocusInCanvas
        var kept: [String: PaneID] = [:]
        for id in tree.leafIDs.reversed() {
            if let shown = registry.surface(for: id).flatMap(address) { kept[shown] = id }
        }
        let root = restoredNode(layout, fallbackCWD: nil, kept: &kept)
        let stays = Set(root.leafIDs)
        let departed = tree.leafIDs.filter { !stays.contains($0) }
        detach(departed.compactMap(registry.surface(for:)))
        var closed = tree
        for id in departed { closed = closed.closing(id) ?? closed }
        for id in departed { handOverHeldExit(id) }
        tree = PaneTree(
            root: root, focusedLeaf: stays.contains(closed.focusedLeaf) ? closed.focusedLeaf : root.leafIDs[0])
        clearZoomIfLeafGone()
        reconcileAndRender()
        if keepsKeyFocus { focusActivePane() }
    }

    private static func shape(of layout: LayoutDocument.Pane) -> LayoutDocument.Pane {
        layout.mapTerminals { LayoutDocument.Terminal(cwd: nil, terminal: $0.terminal) }
    }

    // A leaf whose address `kept` holds takes that pane, and any other leaf is a new pane.
    private func restoredNode(
        _ pane: LayoutDocument.Pane, fallbackCWD: URL?, kept: inout [String: PaneID]
    ) -> PaneNode {
        switch pane {
        case .leaf(let terminal):
            if let id = terminal.terminal.flatMap({ kept.removeValue(forKey: $0) }) { return .leaf(id) }
            let id = mintPaneID()
            cwdByLeaf[id] = terminal.cwd.map { URL(fileURLWithPath: $0) } ?? fallbackCWD
            restoredTokenByLeaf[id] = terminal.pane
            return .leaf(id)
        case .split(let axis, let ratio, let a, let b):
            let id = mintSplitID()
            return .split(
                id: id, axis: axis == .vertical ? .vertical : .horizontal, ratio: ratio,
                a: restoredNode(a, fallbackCWD: fallbackCWD, kept: &kept),
                b: restoredNode(b, fallbackCWD: fallbackCWD, kept: &kept))
        }
    }

    func focusLeaf(_ id: PaneID) { focus(id) }

    func split(_ axis: SplitAxis) {
        guard hostByLeaf[tree.focusedLeaf] != nil else { return }
        guard split(tree.focusedLeaf, axis: axis, command: nil, focusing: true) != nil else {
            NSSound.beep()
            return
        }
    }

    func split(token: Int, axis: SplitAxis, command: PaneProgram?, cwd: URL?, restoring: Int? = nil) -> Int? {
        guard let leaf = leafID(token: token) else { return nil }
        let keepsKeyFocus = holdsKeyFocusInCanvas
        guard
            let opened = split(
                leaf, axis: axis, command: command, cwd: cwd, restoring: restoring, focusing: false)
        else { return nil }
        if keepsKeyFocus { registry.surface(for: tree.focusedLeaf)?.focus() }
        return tokenByLeaf[opened]
    }

    private func split(
        _ source: PaneID, axis: SplitAxis, command: PaneProgram?, cwd: URL? = nil, restoring: Int? = nil,
        focusing: Bool
    ) -> PaneID? {
        guard let host = hostByLeaf[source], Self.hasRoomToSplit(host, axis) else { return nil }

        let focused = tree.focusedLeaf
        let newLeaf = mintPaneID()
        let newSplit = mintSplitID()
        let inherited = cwd ?? registry.surface(for: source)?.currentDirectory ?? cwdByLeaf[source]
        cwdByLeaf[newLeaf] = removedWorktree()?.relocating(inherited) ?? inherited
        if let command { startupCommandByLeaf[newLeaf] = command }
        restoredTokenByLeaf[newLeaf] = restoring
        tree = tree.splitting(source, axis: axis, newLeaf: newLeaf, newSplit: newSplit)
        if !focusing { tree.focusedLeaf = focused }
        reconcileAndRender()
        canvasView.layoutSubtreeIfNeeded()
        if focusing { focusActivePane() }
        if !Motion.isReduceMotionEnabled(), let split = splitViewByID[newSplit] {
            split.animateSplitIn(
                duration: Motion.pageSlideDuration, timing: Motion.landingTiming,
                suspendGrids: { [weak self] suspended in
                    for surface in self?.allSurfaces ?? [] { surface.setSizeSyncSuspended(suspended) }
                })
        }
        return newLeaf
    }

    func hasRoomToSplit(token: Int, axis: SplitAxis) -> Bool {
        guard let host = leafID(token: token).flatMap({ hostByLeaf[$0] }) else { return false }
        return Self.hasRoomToSplit(host, axis)
    }

    private static func hasRoomToSplit(_ host: PanelHostView, _ axis: SplitAxis) -> Bool {
        let size = host.bounds.size
        return (axis == .vertical ? size.width : size.height) >= minSplitExtent
    }

    private func refreshHeaderControls(of id: PaneID, _ host: PanelHostView) {
        guard let header = host.header else { return }
        header.setEnabled(zoomedLeaf != nil || canEnterFocusMode, .focusMode)
        header.setEnabled(zoomedLeaf == nil && Self.hasRoomToSplit(host, .vertical), .splitVertical)
        header.setEnabled(zoomedLeaf == nil && Self.hasRoomToSplit(host, .horizontal), .splitHorizontal)
    }

    // A rebuild takes the canvas's views out of the window, which drops a pane's first responder.
    private var holdsKeyFocusInCanvas: Bool {
        (canvasView.window?.firstResponder as? NSView)?.isDescendant(of: canvasView) == true
    }

    private func leafID(token: Int) -> PaneID? { tokenByLeaf.first { $0.value == token }?.key }

    func updateRecord(token: Int, _ change: (inout PaneRecord) -> Void) {
        guard let leaf = leafID(token: token) else { return }
        change(&recordByLeaf[leaf, default: PaneRecord()])
    }

    func resize(_ direction: Direction) {
        let axis: SplitAxis = (direction == .left || direction == .right) ? .vertical : .horizontal
        let positive = (direction == .right || direction == .down)
        guard let split = tree.edgeSplitID(for: tree.focusedLeaf, axis: axis, positive: positive),
            let current = tree.ratio(of: split)
        else {
            NSSound.beep()
            return
        }
        let step = positive ? Self.resizeStep : -Self.resizeStep
        guard applyRatio(current + step, to: split, axis: axis) else {
            NSSound.beep()
            return
        }
    }

    @discardableResult
    private func applyRatio(_ proposed: Double, to split: SplitID, axis: SplitAxis) -> Bool {
        guard let current = tree.ratio(of: split) else { return false }
        let minRatio = minRatioForSplit(split, axis: axis)
        let next = min(max(proposed, minRatio), 1 - minRatio)
        guard abs(next - current) > 1e-6 else { return false }
        tree = tree.settingRatio(split, to: next)
        if let container = splitViewByID[split] {
            container.setRatio(next)
        } else {
            reconcileAndRender()
            focusActivePane()
        }
        return true
    }

    private func minRatioForSplit(_ split: SplitID, axis: SplitAxis) -> Double {
        guard let view = splitViewByID[split] else { return Self.minSplitRatio }
        let extent = axis == .vertical ? view.bounds.width : view.bounds.height
        guard extent > 0 else { return Self.minSplitRatio }
        let floor = Double(Self.minSplitExtent + ChromeMetrics.panelGap / 2)
        return min(0.5, floor / Double(extent))
    }

    @discardableResult
    func closeFocused() -> Bool { close(tree.focusedLeaf, refocusing: true) }

    @discardableResult
    func close(token: Int) -> Bool {
        guard let leaf = leafID(token: token) else { return false }
        return close(leaf, refocusing: holdsKeyFocusInCanvas)
    }

    private func close(_ leaf: PaneID, refocusing: Bool) -> Bool {
        guard let next = tree.closing(leaf) else { return false }
        handOverHeldExit(leaf)
        let closing = captureDyingPane(leaf)
        tree = next
        clearZoomIfLeafGone()
        reconcileAndRender()
        dissolveClosedPane(closing)
        if refocusing { focusActivePane() }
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

    @objc func copyFromSurface(_ sender: Any?) {
        guard let text = registry.surface(for: tree.focusedLeaf)?.copySelection(), !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc func pasteToSurface(_ sender: Any?) {
        guard let text = NSPasteboard.general.string(forType: .string) else { return }
        registry.surface(for: tree.focusedLeaf)?.paste(text)
    }

    func shutdown() {
        tokenByLeaf.keys.forEach(handOverHeldExit)
        registry.terminateAll()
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
        let leaf = leafID(of: s)
        if let leaf { exitHold.recordMark(leaf, exitCode: result.exitCode) }
        if let id = surfaceID(of: s) { onCommandFinished?(id, result) }
        if let leaf, exitHold.hasExited(leaf) { closeExited(leaf) }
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
    func surface(_ s: TerminalSurface, hoveredLinkDidChange url: String?) {
        guard let id = leafID(of: s), let host = hostByLeaf[id] else { return }
        LinkPreviewPresenter.shared.update(url, near: host)
    }
    func surface(_ s: TerminalSurface, reattachedWithLabels labels: [String: String]) -> [String: String] {
        guard let id = leafID(of: s) else { return [:] }
        let saved = recordByLeaf[id].flatMap { LayoutDocument.Record($0) }
        defer {
            onSurfaceEvent?(s, .recordLoaded)
            if recordByLeaf[id].flatMap({ LayoutDocument.Record($0) }) != saved { onLayoutChanged?() }
        }
        return recordByLeaf[id, default: PaneRecord()].load(labels)
    }
    func surfaceDidExit(_ s: TerminalSurface, code: Int32?) {
        guard let id = leafID(of: s) else { return }
        onSurfaceExited?(s)
        guard exitHold.closesOnExit(id), let token = tokenByLeaf[id] else { return closePane(id) }
        let lastLines = s.text(lastLines: LaunchedExitHold<PaneID>.tailLines)
        let exitCode = code.map(Int.init)
        exitHold.recordEnd(id, exitCode: exitCode, lastLines: lastLines)
        RunOutput.save(s, token: token) { [weak self] in
            self?.exited(id, exitCode: exitCode, lastLines: lastLines, outputFile: $0)
        }
    }

    private func exited(_ id: PaneID, exitCode: Int?, lastLines: String?, outputFile: URL?) {
        exitHold.recordExit(id, exitCode: exitCode, lastLines: lastLines, outputFile: outputFile)
        if exitHold.hasMark(id) { return closeExited(id) }
        DispatchQueue.main.asyncAfter(deadline: .now() + LaunchedExitHold<PaneID>.markGrace) { [weak self] in
            self?.closeExited(id)
        }
    }

    private func closeExited(_ id: PaneID) {
        guard let token = tokenByLeaf[id], let exit = exitHold.take(id) else { return }
        handOver(exit, of: id, token: token)
        closePane(id)
    }

    private func handOverHeldExit(_ id: PaneID) {
        guard let token = tokenByLeaf[id], let exit = exitHold.takeAtClose(id) else { return }
        handOver(exit, of: id, token: token)
    }

    private func handOver(_ exit: (exitCode: Int?, lastLines: String?, outputFile: URL?), of id: PaneID, token: Int) {
        onLaunchedPaneExited?(
            LaunchedPaneExit(
                token: token, record: recordByLeaf[id] ?? PaneRecord(), exitCode: exit.exitCode,
                lastLines: exit.lastLines, outputFile: exit.outputFile))
    }

    func surfaceDidFailToStart(_ s: TerminalSurface) {
        guard let id = leafID(of: s) else { return }
        onSurfaceStartFailed?(
            { [weak self] in self?.retryStart(id) },
            { [weak self] in self?.closePane(id) })
    }

    private func closePane(_ id: PaneID) {
        guard let next = tree.closing(id) else {
            onLastPaneClosed?()
            return
        }
        handOverHeldExit(id)
        let closing = captureDyingPane(id)
        tree = next
        clearZoomIfLeafGone()
        reconcileAndRender()
        dissolveClosedPane(closing)
        if !isToolFloatOpen() { registry.surface(for: tree.focusedLeaf)?.focus() }
    }

    private func retryStart(_ id: PaneID) {
        guard let surface = registry.surface(for: id), let surfaceID = surfaceIDByLeaf[id],
            let launch = launchByLeaf[id]
        else { return }
        startSurface(surface, surfaceID, launch, recordByLeaf[id]?.serverLabels ?? [:])
    }

    private func leafID(of surface: TerminalSurface) -> PaneID? {
        registry.ids.first { registry.surface(for: $0) === surface }
    }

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
                token: token, surfaceID: surfaceID, surface: surface, location: .tree,
                cwd: surface.currentDirectory ?? cwdByLeaf[id], record: recordByLeaf[id] ?? PaneRecord())
        }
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
