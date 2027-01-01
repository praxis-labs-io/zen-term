import AppKit
import LayoutKit
import PageKit
import PaneKit
import TabKit
import TerminalKit
import WorktreeKit
import ZenTermCore

import struct ZenTermCore.GeneralConfig

/// Per window, not per app: a surface is one `NSView` and lives in one view hierarchy.
final class ToolFloatController: NSObject, TerminalSurfaceDelegate {
    private let presentOverlay: (SurfaceFloatOverlay) -> Void
    private let toolHome: (String) -> NSView?
    private let paneHome: (SurfaceID) -> NSView?
    private let sessionCWD: () -> URL?
    private let sessionMachine: () -> ShellMachine
    private let servesSurface: (TerminalSurface) -> Bool
    private let yieldFocus: () -> Void
    private let restoreFocus: () -> Void
    private let restoreFocusSurface: ((SurfaceID?) -> Void)?
    /// Optional: `TabList.activeID` traps on an empty list, and `closeTab` empties it before teardown reads this.
    private let currentTabID: () -> TabID?
    private let makeSurface: () -> TerminalSurface
    private let startShell: ToolFloatStart
    /// Its completion must arrive on the main thread: the continuation mutates state and presents the overlay.
    var probeRepo: (URL?, ShellMachine, @escaping (GitRepo.Probe) -> Void) -> GitRepoStatus.RefreshToken
    private var toggleGeneration = 0
    private var pendingProbe: GitRepoStatus.RefreshToken? { didSet { oldValue?.cancel() } }

    private var pendingOpen: ToolFloat?

    /// Set while a pending open replaced a shown float, so the panes stay covered across the probe.
    private var holdsCover = false

    // A nil spec is a tab's float pane: shown here, owned and ended by its tab.
    private var activeFloat: (spec: ToolFloat?, content: PaneContent, overlay: SurfaceFloatOverlay, tab: TabID?)? {
        didSet { if oldValue?.overlay !== activeFloat?.overlay { headerMenu?.close() } }
    }

    // Its items act on the float on screen, so it closes with the one it was opened from.
    private var headerMenu: RowMenu?

    private var shownPane: SurfaceID?
    private var liveFloats: [String: LiveFloat] = [:]

    private var departures: [ObjectIdentifier: (overlay: SurfaceFloatOverlay, tab: TabID?, pane: SurfaceID?)] = [:]

    var onStateChanged: (() -> Void)?
    var onRequestToast: ((ToastContent) -> Void)?
    var onToolMissing: ((ToastContent) -> Void)?
    var onNotification: ((SurfaceID, TerminalNotification, ToolFloat, TabID?) -> Void)?

    var onProgress: ((SurfaceID, TerminalProgress?) -> Void)?

    var onProgramStatus: ((SurfaceID, TerminalProgramStatus?) -> Void)?

    var onTitle: ((SurfaceID, String) -> Void)?

    var onSurfaceRegistered: ((SurfaceID, TabID?) -> Void)?

    var onProgramLaunched: ((SurfaceID, String) -> Void)?

    var onSurfaceReleased: ((SurfaceID, Int?) -> Void)?
    var onSurfaceExited: ((TerminalSurface) -> Void)?

    /// A float is seen when it is shown, not when it takes first responder: showing is the only moment it is looked at.
    var onShown: ((SurfaceID) -> Void)?
    var onFocusChanged: (() -> Void)?

    // Keyed by the surface object: `surfaceForFloat` reuses a live surface, and a rebuilt registry key can disagree.
    private(set) var idBySurface: [ObjectIdentifier: SurfaceID] = [:]

    var onSurfaceEvent: ((TerminalSurface, SurfaceEvent) -> Void)?

    // A float pane is named like any pane, from the tab that owns it.
    var paneHeaderContent: ((SurfaceID, TerminalSurface) -> PaneHeader.Content?)?
    // A float's program is read like a pane's, so an agent under a runtime shows as the agent.
    var program: ((SurfaceID, TerminalSurface) -> RunningProgram?)?
    var onHeaderControl: ((PaneHeader.Control) -> Void)?
    var onEdit: ((String) -> Void)?
    // A page in Scratch still answers to its tab, which builds its header.
    var scratchTab: ((TabID) -> TabController?)?
    var onScratchChanged: (() -> Void)?
    var onScratchPageReleased: ((Int) -> Void)?
    var pageImages = PageImageStore.shared

    init(
        presentOverlay: @escaping (SurfaceFloatOverlay) -> Void,
        toolHome: @escaping (String) -> NSView? = { _ in nil },
        paneHome: @escaping (SurfaceID) -> NSView? = { _ in nil },
        sessionCWD: @escaping () -> URL?,
        sessionMachine: @escaping () -> ShellMachine = { .thisMac },
        servesSurface: @escaping (TerminalSurface) -> Bool = { _ in true },
        yieldFocus: @escaping () -> Void,
        restoreFocus: @escaping () -> Void,
        restoreFocusSurface: ((SurfaceID?) -> Void)? = nil,
        currentTabID: @escaping () -> TabID? = { nil },
        makeSurface: @escaping () -> TerminalSurface = TerminalSurfaceFactory.make,
        startShell: @escaping ToolFloatStart = { _, surface, id, config, _ in startSurfaceNow(surface, id, config, [:])
        },
        probeRepo: @escaping (URL?, ShellMachine, @escaping (GitRepo.Probe) -> Void) -> GitRepoStatus.RefreshToken = {
            GitRepoStatus.probe($0, on: $1.name.map(Machine.remote) ?? .thisMac, completion: $2)
        }
    ) {
        self.presentOverlay = presentOverlay
        self.toolHome = toolHome
        self.paneHome = paneHome
        self.sessionCWD = sessionCWD
        self.sessionMachine = sessionMachine
        self.servesSurface = servesSurface
        self.yieldFocus = yieldFocus
        self.restoreFocus = restoreFocus
        self.restoreFocusSurface = restoreFocusSurface
        self.currentTabID = currentTabID
        self.makeSurface = makeSurface
        self.startShell = startShell
        self.probeRepo = probeRepo
        super.init()
    }

    var isOpen: Bool { activeFloat != nil }
    var coversPanes: Bool { isOpen || holdsCover }
    var activeID: String? { activeFloat?.spec?.id }

    var shownPaneSurface: SurfaceID? {
        guard let active = activeFloat, active.spec == nil else { return nil }
        return shownPane
    }

    var hasBusy: Bool { allSurfaces.contains(where: \.isBusy) }

    func surfaces(in tab: TabID) -> [TerminalSurface] {
        liveFloats.values.filter { $0.tab == tab }.compactMap(\.surface)
    }

    func hasBusyInScope(_ tab: TabID) -> Bool { surfaces(in: tab).contains(where: \.isBusy) }

    func hiddenRunningTitles(scope tab: TabID?) -> [String] {
        runningTitles(scope: tab) { [shownSurface] in shownSurface !== $0 }
    }

    func runningTitles(scope tab: TabID?, where include: (TerminalSurface) -> Bool = { _ in true }) -> [String] {
        liveFloats.values
            .filter { $0.tab == tab && $0.surface.map { $0.isBusy && include($0) } == true }
            .map(\.spec.title)
            .sorted()
    }

    private func registryKey(for spec: ToolFloat) -> String {
        ToolFloat.registryKey(spec.id, in: scopedTab(for: spec))
    }

    private func scopedTab(for spec: ToolFloat) -> TabID? {
        spec.scope == .tab ? currentTabID() : nil
    }

    /// Registry membership rather than `isBusy`: membership pushes through `onStateChanged`, `isBusy` needs polling.
    func isLiveInBackground(_ id: String) -> Bool {
        guard activeID != id else { return false }
        if liveFloats[id] != nil { return true }
        return liveFloats[ToolFloat.registryKey(id, in: currentTabID())] != nil
    }

    func isBusy(_ id: String) -> Bool {
        if let live = liveFloats[id] { return live.surface?.isBusy == true }
        return liveFloats[ToolFloat.registryKey(id, in: currentTabID())]?.surface?.isBusy == true
    }

    func holdsPage(_ id: String) -> Bool {
        let live = liveFloats[id] ?? liveFloats[ToolFloat.registryKey(id, in: currentTabID())]
        return live?.content.page != nil
    }

    func surfaceID(_ id: String) -> SurfaceID? {
        let live = liveFloats[id] ?? liveFloats[ToolFloat.registryKey(id, in: currentTabID())]
        guard let surface = live?.surface ?? (activeID == id ? shownSurface : nil) else {
            return nil
        }
        return idBySurface[ObjectIdentifier(surface)]
    }

    func surface(_ id: SurfaceID) -> TerminalSurface? {
        allSurfaces.first { idBySurface[ObjectIdentifier($0)] == id }
    }

    func float(of id: SurfaceID) -> (spec: ToolFloat, tab: TabID?)? {
        if let active = activeFloat, let spec = active.spec, active.content.terminal.flatMap(surfaceID(of:)) == id {
            return (spec, active.tab)
        }
        return liveFloats.values.first { $0.surface.flatMap(surfaceID(of:)) == id }.map { ($0.spec, $0.tab) }
    }

    func isFloat(_ id: SurfaceID) -> Bool { float(of: id) != nil || shownPaneSurface == id }

    private func surfaceID(of surface: TerminalSurface) -> SurfaceID? { idBySurface[ObjectIdentifier(surface)] }

    var allSurfaces: [TerminalSurface] {
        var result = liveFloats.values.compactMap(\.surface)
        if let active = activeFloat, active.spec != nil, let surface = active.content.terminal,
            !result.contains(where: { $0 === surface })
        {
            result.append(surface)
        }
        return result
    }

    // The shown program that hiding its float would end.
    var surfaceEndedByHiding: TerminalSurface? {
        activeFloat?.spec?.persist == .ephemeral ? shownSurface : nil
    }

    var shownSurface: TerminalSurface? { activeFloat?.content.terminal }

    func refocus() {
        guard let active = activeFloat else { return }
        active.content.focus()
        onFocusChanged?()
    }

    func setHoldsKeyFocus(_ holds: Bool) {
        holdsKeyFocus = holds
        syncFocus()
    }

    private var holdsKeyFocus = true

    func setFocusedSurfaceRendersFocused(_ focused: Bool) {
        focusedSurfaceRendersFocused = focused
        syncFocus()
    }

    private var focusedSurfaceRendersFocused = true

    private func syncFocus() {
        shownSurface?.setFocused(holdsKeyFocus && focusedSurfaceRendersFocused)
    }

    func reapplyTerminalBehavior() { activeFloat?.overlay.reapplyTerminalBehavior() }

    func toggle(_ spec: ToolFloat) {
        if pendingOpen?.id == spec.id {
            cancelPendingOpen()
            return
        }
        if activeID == spec.id {
            close()
            return
        }
        let covering = coversPanes
        pendingOpen = nil
        pendingProbe = nil
        toggleGeneration += 1

        let machine = sessionMachine()
        let cwd = machine.name == nil ? spec.dir ?? sessionCWD() : sessionCWD()
        let resolves = spec.requiresGitRepo || spec.persist == .directory
        let checks = machine.name != nil && !spec.command.isEmpty
        if !resolves, !checks || reusable(spec, anchor: nil, on: machine) != nil {
            holdsCover = false
            show(spec, cwd: cwd, anchor: nil, on: machine)
            return
        }
        holdsCover = covering
        if activeFloat != nil { close() }
        let generation = toggleGeneration
        pendingOpen = spec
        let settle: (GitRepo.Probe, Bool?) -> Void = { [weak self] repo, installed in
            guard let self, generation == self.toggleGeneration else { return }
            self.pendingOpen = nil
            let held = self.holdsCover
            self.holdsCover = false
            switch ToolFloatLaunch.outcome(spec, cwd: cwd, on: machine, repo: repo, installed: installed) {
            case .open(let anchor): return self.show(spec, cwd: cwd, anchor: anchor, on: machine)
            case .notRepo(let toast): self.onRequestToast?(toast)
            case .missingTool(let toast): self.onToolMissing?(toast)
            }
            if held { self.onStateChanged?() }
        }
        let preflight: (GitRepo.Probe) -> Void = { [weak self] repo in
            let anchor = ToolFloatLaunch.anchor(spec, cwd: cwd, repoRoot: repo.facts?.root)
            guard checks, self?.reusable(spec, anchor: anchor, on: machine) == nil else { return settle(repo, true) }
            ToolFloatLaunch.isInstalled(spec.command, in: cwd, on: machine) { settle(repo, $0) }
        }
        guard resolves else { return preflight(.notARepo) }
        pendingProbe = probeRepo(cwd, machine, preflight)
    }

    func cancelPendingOpen() {
        pendingProbe = nil
        guard pendingOpen != nil else { return }
        pendingOpen = nil
        toggleGeneration += 1
        guard holdsCover else { return }
        holdsCover = false
        onStateChanged?()
    }

    func reveal(_ id: SurfaceID) {
        if shownSurface.flatMap(surfaceID(of:)) == id { return refocus() }
        liveFloats.values.first { $0.surface.flatMap(surfaceID(of:)) == id }.map(reveal)
    }

    func revealScratch(in tab: TabID, transferring: Bool = false) {
        if showsScratch(in: tab) { return refocus() }
        liveFloats[ToolFloat.scratchKey(tab)].map { reveal($0, transferring: transferring) }
    }

    func scratchOverlay(in tab: TabID) -> SurfaceFloatOverlay? {
        showsScratch(in: tab) ? activeFloat?.overlay : nil
    }

    private func reveal(_ live: LiveFloat) { reveal(live, transferring: false) }

    private func reveal(_ live: LiveFloat, transferring: Bool) {
        cancelPendingOpen()
        present(live.spec, live.content, tab: live.tab, transferring: transferring)
    }

    func paneOverlay(_ id: SurfaceID, in tab: TabID) -> SurfaceFloatOverlay? {
        guard shownPaneSurface == id, activeFloat?.tab == tab else { return nil }
        return activeFloat?.overlay
    }

    func showPane(_ surface: TerminalSurface, id: SurfaceID, tab: TabID, docks: Bool, transferring: Bool = false) {
        if shownPaneSurface == id { return refocus() }
        cancelPendingOpen()
        present(nil, .terminal(surface), tab: tab, pane: id, docks: docks, transferring: transferring)
    }

    func hidePane(_ id: SurfaceID) {
        guard shownPaneSurface == id else { return }
        close()
    }

    func removePanePresentation(_ id: SurfaceID) { removePanePresentation(id, transferring: false) }

    func removePanePresentation(_ id: SurfaceID, transferring: Bool) {
        for (key, departure) in departures where departure.pane == id {
            departures.removeValue(forKey: key)?.overlay.removeFromSuperview()
        }
        if shownPaneSurface == id { close(transition: nil, immediately: transferring) }
    }

    private func show(_ spec: ToolFloat, cwd: URL?, anchor: URL?, on machine: ShellMachine) {
        let content = contentForFloat(spec, cwd: cwd, anchor: anchor, on: machine)
        if let surface = content.terminal, surfaceID(of: surface) == nil { return }
        present(spec, content, tab: scopedTab(for: spec))
    }

    private func present(
        _ spec: ToolFloat?, _ content: PaneContent, tab: TabID?, pane: SurfaceID? = nil, docks: Bool = false,
        transferring: Bool = false, takesKeyboard: Bool = true
    ) {
        let overlay: SurfaceFloatOverlay
        let key = ObjectIdentifier(content.view)
        let prior = departures.removeValue(forKey: key)?.overlay
        let pose = prior?.flightPose
        prior?.removeFromSuperview()
        let swapping = activeFloat != nil
        switch content {
        case .terminal(let surface):
            overlay = SurfaceFloatOverlay(
                card: spec ?? ToolFloat.paneCard, surface: surface,
                headerContent: headerContent(spec, surface, pane: pane),
                controls: spec?.headerControls ?? ToolFloat.paneHeaderControls(docks: docks),
                showsNotices: pane != nil, onControl: { [weak self] in self?.onHeaderControl?($0) },
                onDismiss: { [weak self] in self?.close() })
        case .page(let page):
            guard let made = pageOverlay(page, in: tab) else { return }
            overlay = made
        }
        if swapping { close(transition: .swapOut) }
        presentOverlay(overlay)
        activeFloat = (spec, content, overlay, tab)
        shownPane = pane
        headerMenu = overlay.header.map { header in
            PaneMenu.attach(to: header) { [weak self] in
                PaneMenu.floatGroups(of: $0, lead: self?.headerMenuLead ?? [])
            }
        }
        if transferring {
            overlay.superview?.layoutSubtreeIfNeeded()
        } else {
            overlay.flyIn(from: home(of: spec, pane: pane), swapping: swapping, resuming: pose)
        }
        if takesKeyboard {
            yieldFocus()
            refocus()
        }
        (pane ?? content.terminal.flatMap(surfaceID(of:))).map { onShown?($0) }
        onStateChanged?()
    }

    var headerMenuLead: [[RowMenu.Item]] {
        guard let active = activeFloat else { return [] }
        if let page = active.content.page { return PaneMenu.page(of: page) }
        guard let id = active.spec?.id, !ToolFloat.isBuiltIn(id) else { return [] }
        return [[RowMenu.Item(title: ToolFloatMenu.Action.edit.title, shortcut: nil) { [onEdit] in onEdit?(id) }]]
    }

    private func home(of spec: ToolFloat?, pane: SurfaceID?) -> FloatHome? {
        if let spec {
            let edge: FloatHome.Edge = GeneralConfig.current.tabBarPosition == .top ? .below : .above
            return toolHome(spec.id).map { FloatHome(view: $0, edge: edge) }
        }
        return pane.flatMap(paneHome).map { FloatHome(view: $0, edge: .trailing) }
    }

    private func pageOverlay(_ page: PageSurface, in tab: TabID?) -> SurfaceFloatOverlay? {
        guard let tab, let holder = scratchTab?(tab) else { return nil }
        let header = holder.scratchHeader(
            for: page, folder: { [weak self] in self?.liveFloats[ToolFloat.scratchKey(tab)]?.pane?.pageFolder },
            onControl: { [weak self] control in
                if control.isDecidedByWindow { self?.onHeaderControl?(control) }
                if control == .hideScratch { self?.close() }
            })
        page.theme = PageTheme.variables()
        let overlay = SurfaceFloatOverlay(
            card: .scratch, content: page.view, header: header, fillsContent: true,
            onDismiss: { [weak self] in self?.close() })
        overlay.onThemeChange = { [weak page] in page?.theme = PageTheme.variables() }
        return overlay
    }

    private func headerContent(_ spec: ToolFloat?, _ surface: TerminalSurface, pane: SurfaceID?) -> PaneHeader.Content {
        let running = idBySurface[ObjectIdentifier(surface)].flatMap { program?($0, surface) }
        return ToolFloat.header(
            spec, surface: surface, running: running, pane: pane.flatMap { paneHeaderContent?($0, surface) })
    }

    func refreshHeader() {
        guard let active = activeFloat, let surface = active.content.terminal else { return }
        active.overlay.header?.content = headerContent(active.spec, surface, pane: shownPane)
    }

    func applyHeaderShown() { activeFloat?.overlay.applyHeaderShown() }

    func endActive() {
        guard let active = activeFloat, active.spec != nil else { return }
        let persists = active.spec?.persist != .ephemeral
        removePresentation()
        guard persists, let key = key(showing: active.content.view) else { return }
        discard(key, by: .user)
    }

    // Ends one tool float, shown or hidden. Every other float keeps running, and a hidden one leaves the screen alone.
    func end(_ id: SurfaceID) {
        if shownPaneSurface == nil, shownSurface.flatMap(surfaceID(of:)) == id { return endActive() }
        guard let (key, live) = liveFloats.first(where: { $0.value.surface.flatMap(surfaceID(of:)) == id })
        else { return }
        removeDeparture(for: live.content.view)
        discard(key, by: .user)
    }

    private func contentForFloat(_ spec: ToolFloat, cwd: URL?, anchor: URL?, on machine: ShellMachine) -> PaneContent {
        let key = registryKey(for: spec)
        if let live = reusable(spec, anchor: anchor, on: machine) { return live }
        discard(key, by: .agent)
        let surface = spawn(spec, tab: scopedTab(for: spec), anchor: anchor, on: machine) { surface, id, token in
            let launch = ToolFloatLaunch.config(spec, cwd: cwd, on: machine, token: token)
            liveFloats[key]?.pane?.launch = launch
            startShell(spec.id, surface, id, launch, spec.command.isEmpty || machine.name != nil)
            if !spec.command.isEmpty { onProgramLaunched?(id, spec.command) }
        }
        return .terminal(surface)
    }

    // A run that failed on another machine leaves its float showing the error with no terminal behind it.
    private func reusable(_ spec: ToolFloat, anchor: URL?, on machine: ShellMachine) -> PaneContent? {
        guard spec.persist != .ephemeral, let live = liveFloats[registryKey(for: spec)] else { return nil }
        guard let surface = live.surface else { return live.content }
        let isServed = machine.name == nil || servesSurface(surface)
        if live.pane != nil { return isServed ? live.content : nil }
        guard live.machine == machine, live.spec.command == spec.command, live.spec.dir == spec.dir,
            spec.persist != .directory || live.anchor?.path == anchor?.path
        else { return nil }
        return isServed ? live.content : nil
    }

    /// Matches the stored spec's id, not the key: a `.tab` key carries a tab prefix the catalog does not.
    func prune(against catalog: [ToolFloat]) {
        let ids = Set(catalog.map(\.id))
        if let pending = pendingOpen, !ids.contains(pending.id) { cancelPendingOpen() }
        if let active = activeFloat, let spec = active.spec, !ids.contains(spec.id) { removePresentation() }
        for key in Array(liveFloats.keys) where !ids.contains(liveFloats[key]?.spec.id ?? key) {
            discard(key, by: .agent)
        }
    }

    func scratch(in tab: TabID) -> PaneHandle? {
        guard let live = liveFloats[ToolFloat.scratchKey(tab)], let pane = live.pane else { return nil }
        return PaneHandle(
            token: pane.token, content: live.content, location: .scratch,
            surfaceID: live.surface.flatMap(surfaceID(of:)), cwd: live.surface?.currentDirectory ?? pane.pageFolder,
            record: pane.record)
    }

    var showsScratch: Bool { activeID == ToolFloat.scratch.id }

    func showsScratch(in tab: TabID) -> Bool { showsScratch && activeFloat?.tab == tab }

    func scratchLayout(in tab: TabID, address: (TerminalSurface) -> String?) -> LayoutDocument.Terminal? {
        liveFloats[ToolFloat.scratchKey(tab)]?.layout(address: address)
    }

    func updateScratchRecord(in tab: TabID, _ change: (inout PaneRecord) -> Void) {
        guard var pane = liveFloats[ToolFloat.scratchKey(tab)]?.pane else { return }
        change(&pane.record)
        liveFloats[ToolFloat.scratchKey(tab)]?.pane = pane
        onScratchChanged?()
    }

    func takeScratchPage(in tab: TabID, record: PaneRecord, folder: URL?) {
        guard let live = liveFloats[ToolFloat.scratchKey(tab)] else { return }
        if live.pane?.record.hasSameParent(as: record) == false { live.content.page?.messages.endPending() }
        liveFloats[ToolFloat.scratchKey(tab)]?.pane?.pageFolder = folder
        updateScratchRecord(in: tab) { $0 = record }
    }

    // As a drawer's page, but hidden unless Scratch already shows: showing would cover the tab and take focus.
    func openScratchPage(
        _ launch: PageLaunch, in tab: TabID, of holder: TabController, cwd: URL?, size: NSSize
    ) -> Int {
        let folder = cwd ?? holder.sessionCWD
        if let held = scratch(in: tab), let page = held.page, page.takes(launch) {
            takeScratchPage(in: tab, record: launch.record, folder: folder)
            page.load(launch, in: folder)
            return held.token
        }
        let shown = showsScratch(in: tab) ? activeFloat?.overlay : nil
        let ended = liveFloats[ToolFloat.scratchKey(tab)]
        let opened = holder.startScratchPage(launch, in: folder)
        receiveScratch(opened, in: tab, on: holder.machine(), size: size)
        if let shown {
            present(.scratch, opened.content, tab: tab, takesKeyboard: shown.holdsKeyboard)
        }
        ended.map { end($0, by: .agent) }
        return opened.token
    }

    func startScratch(
        in tab: TabID, config: TerminalSurfaceConfig, on machine: ShellMachine, size: NSSize,
        restoring token: Int? = nil, keepsOnRestore: Bool = false, record: PaneRecord = PaneRecord(),
        command: String? = nil, start: SurfaceStart
    ) {
        let surface = spawn(.scratch, tab: tab, on: machine, restoring: token, keepsOnRestore: keepsOnRestore) {
            surface, id, pane in
            var launch = config
            if let pane { launch.environment = PaneEnvironment.variables(base: launch.environment, token: pane) }
            if size.width > 0, size.height > 0 { surface.view.setFrameSize(size) }
            liveFloats[ToolFloat.scratchKey(tab)]?.pane?.launch = launch
            start(surface, id, launch, [:])
            if let command { onProgramLaunched?(id, command) }
        }
        if surfaceID(of: surface) != nil {
            liveFloats[ToolFloat.scratchKey(tab)]?.pane?.record = record
        }
        onStateChanged?()
    }

    // Hands Scratch's pane over still running, and leaves Scratch empty.
    func releaseScratch(in tab: TabID) -> PaneInTransit? {
        let wasShown = showsScratch(in: tab)
        guard let live = liveFloats.removeValue(forKey: ToolFloat.scratchKey(tab)), let pane = live.pane else {
            return nil
        }
        removeDeparture(for: live.content.view)
        if wasShown { activeFloat?.overlay.removeFromSuperview() }
        if wasShown { activeFloat = nil }
        let id = live.surface.flatMap { idBySurface.removeValue(forKey: ObjectIdentifier($0)) }
        if wasShown {
            if let restoreFocusSurface { restoreFocusSurface(id) } else { restoreFocus() }
        }
        onStateChanged?()
        onScratchChanged?()
        return PaneInTransit(
            content: live.content, token: pane.token, surfaceID: id,
            cwd: live.surface?.currentDirectory ?? pane.pageFolder, record: pane.record, launch: pane.launch)
    }

    // Takes a live pane, hidden. The caller has emptied Scratch.
    func receiveScratch(_ pane: PaneInTransit, in tab: TabID, on machine: ShellMachine, size: NSSize = .zero) {
        if let surface = pane.content.terminal {
            surface.delegate = self
            idBySurface[ObjectIdentifier(surface)] = pane.surfaceID
        }
        pane.content.page?.delegate = scratchTab?(tab)
        pane.content.view.removeFromSuperview()
        if size.width > 0, size.height > 0 { pane.content.view.setFrameSize(size) }
        NavRegistry.shared.register(token: pane.token) { _ in }
        liveFloats[ToolFloat.scratchKey(tab)] = LiveFloat(
            content: pane.content, spec: .scratch, tab: tab, machine: machine,
            pane: LiveFloat.Pane(
                token: pane.token, keepsOnRestore: true, pageFolder: pane.content.page == nil ? nil : pane.cwd,
                record: pane.record, launch: pane.launch))
        onStateChanged?()
        onScratchChanged?()
    }

    func scratchPageChanged(_ page: PageSurface) {
        guard let live = liveFloats.values.first(where: { $0.content.page === page }) else { return }
        if let active = activeFloat, active.content.page === page, let header = active.overlay.header,
            let tab = live.tab
        {
            PagePanel.refresh(header, showing: page, workspace: scratchTab?(tab)?.openedCWD)
        }
        onScratchChanged?()
    }

    func scratchToken(of page: PageSurface) -> Int? {
        liveFloats.values.first { $0.content.page === page }?.pane?.token
    }

    func canRestoreScratch(in tab: TabID) -> Bool {
        guard let live = liveFloats[ToolFloat.scratchKey(tab)] else { return true }
        return live.surface?.hasTakenInput == false && live.pane?.keepsOnRestore != true
    }

    func adoptScratch(
        in tab: TabID, on machine: ShellMachine, size: NSSize, start: () -> Void, overflow: (PaneInTransit) -> Void
    ) {
        let shown = showsScratch(in: tab)
        guard canRestoreScratch(in: tab) else {
            let own = releaseScratch(in: tab)
            start()
            let found = releaseScratch(in: tab)
            own.map { receiveScratch($0, in: tab, on: machine, size: size) }
            if shown { revealScratch(in: tab) }
            found.map(overflow)
            return
        }
        endScratch(in: tab, by: .agent)
        start()
        if shown { revealScratch(in: tab) }
    }

    func endScratch(in tab: TabID, by closer: TerminalCloser) {
        if showsScratch(in: tab) { removePresentation() }
        discard(ToolFloat.scratchKey(tab), by: closer)
    }

    private func spawn(
        _ spec: ToolFloat, tab: TabID?, anchor: URL? = nil, on machine: ShellMachine, restoring token: Int? = nil,
        keepsOnRestore: Bool = false, start: (TerminalSurface, SurfaceID, Int?) -> Void
    ) -> TerminalSurface {
        let surface = makeSurface()
        surface.delegate = self
        let id = SurfaceIDs.mint()
        let object = ObjectIdentifier(surface)
        idBySurface[object] = id
        var pane: LiveFloat.Pane?
        if spec.id == ToolFloat.scratch.id {
            let token = NavRegistry.shared.mintToken(restoring: token)
            NavRegistry.shared.register(token: token) { _ in }
            pane = LiveFloat.Pane(token: token, keepsOnRestore: keepsOnRestore)
        }
        if spec.persist != .ephemeral {
            liveFloats[ToolFloat.registryKey(spec.id, in: tab)] = LiveFloat(
                content: .terminal(surface), spec: spec, tab: tab, machine: machine, anchor: anchor, pane: pane)
        }
        onSurfaceRegistered?(id, tab)
        start(surface, id, pane?.token)
        if pane != nil { onScratchChanged?() }
        return surface
    }

    /// Clears the entry before terminate so a synchronous `surfaceDidExit` cannot resurrect it.
    private func discard(_ key: String, by closer: TerminalCloser) {
        guard let live = liveFloats.removeValue(forKey: key) else { return }
        end(live, by: closer)
        onStateChanged?()
    }

    private func end(_ live: LiveFloat, by closer: TerminalCloser, keepingPageImage: Bool = false) {
        if let surface = live.surface { release(surface, token: live.pane?.token, by: closer) }
        guard let page = live.content.page, let token = live.pane?.token else { return }
        page.end()
        NavRegistry.shared.unregister(token: token)
        if !keepingPageImage {
            let store = pageImages
            Task { await store.discard(token) }
        }
        onScratchPageReleased?(token)
        onScratchChanged?()
    }

    /// Terminates `surface` and drops its `SurfaceID`, so attention for a gone float cannot outlive it.
    private func release(_ surface: TerminalSurface, token: Int? = nil, by closer: TerminalCloser) {
        let object = ObjectIdentifier(surface)
        guard let id = idBySurface.removeValue(forKey: object) else { return }
        token.map(NavRegistry.shared.unregister)
        onSurfaceReleased?(id, token)
        surface.terminate(by: closer)
        if token != nil { onScratchChanged?() }
    }

    /// By view: a key rebuilt from a spec can disagree with the key the entry was filed under.
    private func key(showing view: NSView) -> String? {
        liveFloats.first { $0.value.content.view === view }?.key
    }

    func close() { close(transition: .hide) }
    func removePresentation() { close(transition: nil) }

    private func close(transition: Motion.FloatFlight?, immediately: Bool = false) {
        cancelPendingOpen()
        guard let active = activeFloat else { return }
        activeFloat = nil
        let overlay = active.overlay
        let key = ObjectIdentifier(active.content.view)
        let survives = active.spec?.persist != .ephemeral
        if survives { departures[key] = (overlay, active.tab, shownPane) }
        active.content.terminal?.setFocused(false)
        let cleanup = { [weak self, weak overlay] in
            guard let overlay else { return }
            overlay.removeFromSuperview()
            if self?.departures[key]?.overlay === overlay { self?.departures[key] = nil }
        }
        if immediately {
            cleanup()
        } else if let transition, survives {
            overlay.flyOut(
                to: home(of: active.spec, pane: shownPane), swapping: transition == .swapOut, completion: cleanup)
        } else {
            overlay.animateOut(completion: cleanup)
        }
        if !survives { active.content.terminal.map { release($0, by: .user) } }
        if transition != .swapOut {
            if let restoreFocusSurface {
                restoreFocusSurface(active.content.terminal.flatMap(surfaceID(of:)))
            } else {
                restoreFocus()
            }
            onStateChanged?()
        }
    }

    private func removeDeparture(for view: NSView) {
        departures.removeValue(forKey: ObjectIdentifier(view))?.overlay.removeFromSuperview()
    }

    func shutdownScope(_ tab: TabID, by closer: TerminalCloser, keepingPageImages: Bool = false) {
        if let active = activeFloat, active.tab == tab {
            cancelPendingOpen()
            activeFloat = nil
            active.overlay.removeFromSuperview()
        }
        for (key, departure) in departures where departure.tab == tab {
            departures.removeValue(forKey: key)?.overlay.removeFromSuperview()
        }
        for key in Array(liveFloats.keys) where liveFloats[key]?.tab == tab {
            liveFloats.removeValue(forKey: key).map { end($0, by: closer, keepingPageImage: keepingPageImages) }
        }
        onStateChanged?()
    }

    // Scratch is kept for its tab, but a tool float ends with the app, and a detach would leave a served one running.
    func endToolFloats() {
        for (key, live) in liveFloats where live.spec.id != ToolFloat.scratch.id { discard(key, by: .agent) }
        if let active = activeFloat, active.spec?.persist == .ephemeral {
            active.content.terminal.map { release($0, by: .agent) }
        }
    }

    func shutdown(by closer: TerminalCloser) {
        cancelPendingOpen()
        activeFloat?.overlay.removeFromSuperview()
        if let active = activeFloat, active.spec?.persist == .ephemeral {
            active.content.terminal.map { release($0, by: closer) }
        }
        activeFloat = nil
        for departure in departures.values { departure.overlay.removeFromSuperview() }
        departures.removeAll()
        for id in Array(liveFloats.keys) { discard(id, by: closer) }
    }

    var shownTarget: (surface: TerminalSurface, host: TerminalModeHost)? {
        guard let active = activeFloat, let surface = active.content.terminal else { return nil }
        return (surface, active.overlay)
    }

    private func relay(_ s: TerminalSurface, _ event: SurfaceEvent) {
        guard s === shownSurface else { return }
        onSurfaceEvent?(s, event)
    }
    func surface(_ s: TerminalSurface, wantsToOpenRemoteFile link: RemoteFileLink) { relay(s, .openRemoteFile(link)) }
    func surface(_ s: TerminalSurface, wantsToOpenRemotePage link: RemoteWebLink) { relay(s, .openRemotePage(link)) }
    func surface(_ s: TerminalSurface, heldLink link: HeldLink) { relay(s, .heldLink(link)) }
    func surface(_ s: TerminalSurface, wantsMenuAt point: CGPoint, link: TerminalLink?) {
        relay(s, .menuWanted(at: point, link: link))
    }
    func surface(_ s: TerminalSurface, scrollPositionDidChange position: TerminalScrollPosition) {
        relay(s, .scrollPosition(position))
    }
    func surfaceSelectionDidChange(_ s: TerminalSurface) {
        relay(s, .selectionChanged)
    }
    func surfaceWantsFocus(_ s: TerminalSurface) {
        if s === shownSurface { refocus() }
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

    func surface(_ s: TerminalSurface, didPostNotification n: TerminalNotification) {
        guard let id = idBySurface[ObjectIdentifier(s)], let entry = float(of: id) else { return }
        onNotification?(id, n, entry.spec, entry.tab)
    }

    func surface(_ s: TerminalSurface, progressDidChange p: TerminalProgress?) {
        guard let id = idBySurface[ObjectIdentifier(s)] else { return }
        onProgress?(id, p)
    }

    func surface(_ s: TerminalSurface, programStatusDidChange status: TerminalProgramStatus?) {
        guard let id = idBySurface[ObjectIdentifier(s)] else { return }
        onProgramStatus?(id, status)
    }

    func surface(_ s: TerminalSurface, titleDidChange title: String) {
        guard let id = idBySurface[ObjectIdentifier(s)] else { return }
        onTitle?(id, title)
    }

    func surface(_ s: TerminalSurface, cwdDidChange url: URL) {
        if shownSurface === s { refreshHeader() }
        if liveFloats.values.contains(where: { $0.surface === s && $0.pane != nil }) { onScratchChanged?() }
    }

    func surface(_ s: TerminalSurface, backgroundDidChange color: Rgb) {
        guard let active = activeFloat, s === shownSurface else { return }
        active.overlay.backgroundOverride = color
    }

    func surface(_ s: TerminalSurface, linkStateDidChange state: TerminalLinkState) {
        paneHeader(of: s)?.linkState = state
    }
    func surface(_ s: TerminalSurface, sizeOwnerDidChange owner: TerminalSizeOwner?) {
        paneHeader(of: s)?.sizeOwner = owner
    }

    // Scratch and a configured tool name their kind in the chip, so only a float pane shows its link or size owner.
    private func paneHeader(of s: TerminalSurface) -> PaneHeader? {
        activeFloat.flatMap { s === $0.content.terminal && shownPane != nil ? $0.overlay.header : nil }
    }

    func surface(_ s: TerminalSurface, hoveredLinkDidChange url: String?) {
        guard let active = activeFloat, s === shownSurface else { return }
        LinkPreviewPresenter.shared.update(url, near: active.overlay)
    }

    func surfaceDidExit(_ s: TerminalSurface, code: Int32?) {
        onSurfaceExited?(s)
        removeDeparture(for: s.view)
        let live = key(showing: s.view).flatMap { liveFloats.removeValue(forKey: $0) }
        let shown = activeFloat.flatMap { s === $0.content.terminal ? $0.overlay : nil }
        guard live != nil || shown != nil else { return }
        let id = idBySurface[ObjectIdentifier(s)]
        if let shown {
            activeFloat = nil
            shown.animateOut { shown.removeFromSuperview() }
        }
        release(s, token: live?.pane?.token, by: .agent)
        if shown != nil {
            if let restoreFocusSurface { restoreFocusSurface(id) } else { restoreFocus() }
        }
        onStateChanged?()
    }

    func surface(_ s: TerminalSurface, reattachedWithLabels labels: [String: String]) -> [String: String] {
        guard let key = key(showing: s.view), var pane = liveFloats[key]?.pane else { return [:] }
        let unlabeled = pane.record.load(labels)
        liveFloats[key]?.pane = pane
        surfaceID(of: s).map { onSurfaceEvent?(s, .recordLoaded($0, pane.record)) }
        onScratchChanged?()
        return unlabeled
    }

    func surface(_ s: TerminalSurface, labelsDidChange labels: [String: String]) {
        surfaceID(of: s).map { onSurfaceEvent?(s, .labelsChanged($0, labels)) }
    }

    func surfaceDidFailToStart(_ s: TerminalSurface) {
        guard let id = idBySurface[ObjectIdentifier(s)], float(of: id) != nil else { return }
        let descriptor = shownSurface === s ? "This tool float" : "A background tool float"
        onRequestToast?(TabController.surfaceFailedToast(descriptor: descriptor))
        surfaceDidExit(s, code: nil)
    }
}
