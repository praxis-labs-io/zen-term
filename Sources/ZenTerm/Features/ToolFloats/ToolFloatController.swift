import AppKit
import TabKit
import TerminalKit
import WorktreeKit

/// Per window, not per app: a surface is one `NSView` and lives in one view hierarchy.
final class ToolFloatController: NSObject, TerminalSurfaceDelegate {
    private let presentOverlay: (SurfaceFloatOverlay) -> Void
    private let sessionCWD: () -> URL?
    private let sessionMachine: () -> ShellMachine
    private let servesSurface: (TerminalSurface) -> Bool
    private let yieldFocus: () -> Void
    private let restoreFocus: () -> Void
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
    private var activeFloat: (spec: ToolFloat?, surface: TerminalSurface, overlay: SurfaceFloatOverlay, tab: TabID?)?

    private var shownPane: SurfaceID?
    private var scratchTokens: [ObjectIdentifier: (token: Int, keepsOnRestore: Bool)] = [:]

    private var liveFloats:
        [String: (surface: TerminalSurface, anchor: URL?, spec: ToolFloat, tab: TabID?, machine: ShellMachine)] = [:]

    /// Its constraints can hold a persistent float's shared `surface.view`, so a fast re-show snaps it away first.
    private var dismissingOverlay: SurfaceFloatOverlay?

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
    var program: ((SurfaceID, TerminalSurface) -> PaneIdentity.Running?)?
    var onHeaderClose: (() -> Void)?

    init(
        presentOverlay: @escaping (SurfaceFloatOverlay) -> Void,
        sessionCWD: @escaping () -> URL?,
        sessionMachine: @escaping () -> ShellMachine = { .thisMac },
        servesSurface: @escaping (TerminalSurface) -> Bool = { _ in true },
        yieldFocus: @escaping () -> Void,
        restoreFocus: @escaping () -> Void,
        currentTabID: @escaping () -> TabID? = { nil },
        makeSurface: @escaping () -> TerminalSurface = TerminalSurfaceFactory.make,
        startShell: @escaping ToolFloatStart = { _, surface, id, config, _ in startSurfaceNow(surface, id, config, [:])
        },
        probeRepo: @escaping (URL?, ShellMachine, @escaping (GitRepo.Probe) -> Void) -> GitRepoStatus.RefreshToken = {
            GitRepoStatus.probe($0, on: $1.name.map(Machine.remote) ?? .thisMac, completion: $2)
        }
    ) {
        self.presentOverlay = presentOverlay
        self.sessionCWD = sessionCWD
        self.sessionMachine = sessionMachine
        self.servesSurface = servesSurface
        self.yieldFocus = yieldFocus
        self.restoreFocus = restoreFocus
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

    // The pane float the last close hid, nil once a tool float closes after it.
    private(set) var lastHiddenPaneSurface: SurfaceID?

    var hasBusy: Bool { allSurfaces.contains(where: \.isBusy) }

    func surfaces(in tab: TabID) -> [TerminalSurface] { liveFloats.values.filter { $0.tab == tab }.map(\.surface) }

    func hasBusyInScope(_ tab: TabID) -> Bool { surfaces(in: tab).contains(where: \.isBusy) }

    func hiddenRunningTitles(scope tab: TabID?) -> [String] {
        runningTitles(scope: tab) { [activeFloat] in activeFloat?.surface !== $0 }
    }

    func runningTitles(scope tab: TabID?, where include: (TerminalSurface) -> Bool = { _ in true }) -> [String] {
        liveFloats.values
            .filter { $0.tab == tab && $0.surface.isBusy && include($0.surface) }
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
        if let live = liveFloats[id] { return live.surface.isBusy }
        return liveFloats[ToolFloat.registryKey(id, in: currentTabID())]?.surface.isBusy == true
    }

    func surfaceID(_ id: String) -> SurfaceID? {
        let live = liveFloats[id] ?? liveFloats[ToolFloat.registryKey(id, in: currentTabID())]
        guard let surface = live?.surface ?? (activeID == id ? activeFloat?.surface : nil) else {
            return nil
        }
        return idBySurface[ObjectIdentifier(surface)]
    }

    func surface(_ id: SurfaceID) -> TerminalSurface? {
        allSurfaces.first { idBySurface[ObjectIdentifier($0)] == id }
    }

    func float(of id: SurfaceID) -> (spec: ToolFloat, tab: TabID?)? {
        if let active = activeFloat, let spec = active.spec, idBySurface[ObjectIdentifier(active.surface)] == id {
            return (spec, active.tab)
        }
        return liveFloats.values.first { idBySurface[ObjectIdentifier($0.surface)] == id }.map { ($0.spec, $0.tab) }
    }

    var allSurfaces: [TerminalSurface] {
        var result = liveFloats.values.map(\.surface)
        if let active = activeFloat, active.spec != nil, !result.contains(where: { $0 === active.surface }) {
            result.append(active.surface)
        }
        return result
    }

    var shownSurface: TerminalSurface? { activeFloat?.surface }

    func refocus() {
        guard let active = activeFloat else { return }
        active.surface.focus()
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
        guard let active = activeFloat else { return }
        active.surface.setFocused(holdsKeyFocus && focusedSurfaceRendersFocused)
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
        guard resolves || checks else {
            holdsCover = false
            if activeFloat != nil { close() }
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
        if let active = activeFloat, idBySurface[ObjectIdentifier(active.surface)] == id {
            return refocus()
        }
        guard let live = liveFloats.values.first(where: { idBySurface[ObjectIdentifier($0.surface)] == id }) else {
            return
        }
        cancelPendingOpen()
        if activeFloat != nil { close() }
        present(live.spec, live.surface, tab: live.tab)
    }

    func showPane(_ surface: TerminalSurface, id: SurfaceID, tab: TabID) {
        if shownPaneSurface == id { return refocus() }
        cancelPendingOpen()
        if activeFloat != nil { close() }
        present(nil, surface, tab: tab, pane: id)
    }

    func hidePane(_ id: SurfaceID) {
        guard shownPaneSurface == id else { return }
        close()
    }

    private func show(_ spec: ToolFloat, cwd: URL?, anchor: URL?, on machine: ShellMachine) {
        let surface = surfaceForFloat(spec, cwd: cwd, anchor: anchor, on: machine)
        if idBySurface[ObjectIdentifier(surface)] != nil { present(spec, surface, tab: scopedTab(for: spec)) }
    }

    private func present(_ spec: ToolFloat?, _ surface: TerminalSurface, tab: TabID?, pane: SurfaceID? = nil) {
        let card = spec ?? ToolFloat.paneCard
        if let dismissing = dismissingOverlay, surface.view.isDescendant(of: dismissing) {
            dismissing.removeFromSuperview()
            dismissingOverlay = nil
        }
        let overlay = SurfaceFloatOverlay(
            card: card, surface: surface, headerContent: headerContent(spec, surface, pane: pane),
            controls: spec?.headerControls ?? ToolFloat.paneHeaderControls, showsNotices: pane != nil,
            onEnd: { [weak self] in self?.onHeaderClose?() }, onDismiss: { [weak self] in self?.close() })
        presentOverlay(overlay)
        activeFloat = (spec, surface, overlay, tab)
        shownPane = pane
        yieldFocus()
        refocus()
        overlay.animateIn()
        (pane ?? idBySurface[ObjectIdentifier(surface)]).map { onShown?($0) }
        onStateChanged?()
    }

    private func headerContent(_ spec: ToolFloat?, _ surface: TerminalSurface, pane: SurfaceID?) -> PaneHeader.Content {
        let running = idBySurface[ObjectIdentifier(surface)].flatMap { program?($0, surface) }
        return ToolFloat.header(
            spec, surface: surface, running: running, pane: pane.flatMap { paneHeaderContent?($0, surface) })
    }

    func refreshHeader() {
        guard let active = activeFloat else { return }
        active.overlay.header?.content = headerContent(active.spec, active.surface, pane: shownPane)
    }

    func applyHeaderShown() { activeFloat?.overlay.applyHeaderShown() }

    func endActive() {
        guard let active = activeFloat, active.spec != nil else { return }
        let persists = active.spec?.persist != .ephemeral
        close()
        guard persists, removeEntry(forSurface: active.surface) else { return }
        release(active.surface, by: .user)
        onStateChanged?()
    }

    private func surfaceForFloat(_ spec: ToolFloat, cwd: URL?, anchor: URL?, on machine: ShellMachine)
        -> TerminalSurface
    {
        let key = registryKey(for: spec)
        if let live = reusable(spec, anchor: anchor, on: machine) { return live }
        discard(key, by: .agent)
        return spawn(spec, tab: scopedTab(for: spec), anchor: anchor, on: machine) { surface, id, token in
            let launch = ToolFloatLaunch.config(spec, cwd: cwd, on: machine, token: token)
            startShell(spec.id, surface, id, launch, spec.command.isEmpty || machine.name != nil)
            if !spec.command.isEmpty { onProgramLaunched?(id, spec.command) }
        }
    }

    // A run that failed on another machine leaves its float showing the error with no terminal behind it.
    private func reusable(_ spec: ToolFloat, anchor: URL?, on machine: ShellMachine) -> TerminalSurface? {
        guard spec.persist != .ephemeral, let live = liveFloats[registryKey(for: spec)], live.machine == machine,
            live.spec.command == spec.command, live.spec.dir == spec.dir,
            spec.persist != .directory || live.anchor?.path == anchor?.path
        else { return nil }
        return machine.name == nil || servesSurface(live.surface) ? live.surface : nil
    }

    /// Matches the stored spec's id, not the key: a `.tab` key carries a tab prefix the catalog does not.
    func prune(against catalog: [ToolFloat]) {
        let ids = Set(catalog.map(\.id))
        if let pending = pendingOpen, !ids.contains(pending.id) { cancelPendingOpen() }
        if let active = activeFloat, let spec = active.spec, !ids.contains(spec.id) { close() }
        for key in Array(liveFloats.keys) where !ids.contains(liveFloats[key]?.spec.id ?? key) {
            discard(key, by: .agent)
        }
    }

    func scratch(in tab: TabID) -> PaneHandle? {
        guard let surface = liveFloats[ToolFloat.registryKey(ToolFloat.scratch.id, in: tab)]?.surface,
            let token = scratchTokens[ObjectIdentifier(surface)]?.token
        else { return nil }
        return PaneHandle(
            token: token, content: .terminal(surface), location: .float,
            surfaceID: idBySurface[ObjectIdentifier(surface)], cwd: surface.currentDirectory)
    }

    func startScratch(
        in tab: TabID, config: TerminalSurfaceConfig, on machine: ShellMachine, size: NSSize,
        restoring token: Int? = nil, keepsOnRestore: Bool = false, command: String? = nil, start: SurfaceStart
    ) {
        _ = spawn(.scratch, tab: tab, on: machine, restoring: token, keepsOnRestore: keepsOnRestore) {
            surface, id, pane in
            var launch = config
            if let pane { launch.environment = PaneEnvironment.variables(base: launch.environment, token: pane) }
            if size.width > 0, size.height > 0 { surface.view.setFrameSize(size) }
            start(surface, id, launch, [:])
            if let command { onProgramLaunched?(id, command) }
        }
        onStateChanged?()
    }

    func canRestoreScratch(in tab: TabID) -> Bool {
        guard let surface = scratch(in: tab)?.surface else { return true }
        return !surface.hasTakenInput && scratchTokens[ObjectIdentifier(surface)]?.keepsOnRestore != true
    }

    func endScratch(in tab: TabID, by closer: TerminalCloser) {
        let key = ToolFloat.registryKey(ToolFloat.scratch.id, in: tab)
        if let live = liveFloats[key], activeFloat?.surface === live.surface { close() }
        discard(key, by: closer)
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
        if spec.id == ToolFloat.scratch.id {
            let token = NavRegistry.shared.mintToken(restoring: token)
            NavRegistry.shared.register(token: token) { _ in }
            scratchTokens[object] = (token, keepsOnRestore)
        }
        if spec.persist != .ephemeral {
            liveFloats[ToolFloat.registryKey(spec.id, in: tab)] = (surface, anchor, spec, tab, machine)
        }
        onSurfaceRegistered?(id, tab)
        start(surface, id, scratchTokens[object]?.token)
        return surface
    }

    /// Clears the entry before terminate so a synchronous `surfaceDidExit` cannot resurrect it.
    private func discard(_ key: String, by closer: TerminalCloser) {
        guard let live = liveFloats.removeValue(forKey: key) else { return }
        release(live.surface, by: closer)
        onStateChanged?()
    }

    /// Terminates `surface` and drops its `SurfaceID`, so attention for a gone float cannot outlive it.
    private func release(_ surface: TerminalSurface, by closer: TerminalCloser) {
        let object = ObjectIdentifier(surface)
        guard let id = idBySurface.removeValue(forKey: object) else { return }
        let token = scratchTokens.removeValue(forKey: object)?.token
        token.map(NavRegistry.shared.unregister)
        onSurfaceReleased?(id, token)
        surface.terminate(by: closer)
    }

    /// By surface: a key rebuilt from a spec can disagree with the key the entry was filed under.
    @discardableResult
    private func removeEntry(forSurface s: TerminalSurface) -> Bool {
        guard let key = liveFloats.first(where: { $0.value.surface === s })?.key else { return false }
        liveFloats.removeValue(forKey: key)
        return true
    }

    /// Parks the overlay before `animateOut`: under Reduce Motion the completion runs synchronously and clears the slot.
    func close() {
        cancelPendingOpen()
        guard let active = activeFloat else { return }
        lastHiddenPaneSurface = active.spec == nil ? shownPane : nil
        activeFloat = nil
        let overlay = active.overlay
        if active.spec?.persist != .ephemeral {
            dismissingOverlay?.removeFromSuperview()
            dismissingOverlay = overlay
        }
        overlay.animateOut { [weak self] in
            overlay.removeFromSuperview()
            if self?.dismissingOverlay === overlay { self?.dismissingOverlay = nil }
        }
        if active.spec?.persist == .ephemeral { release(active.surface, by: .user) }
        restoreFocus()
        onStateChanged?()
    }

    func shutdownScope(_ tab: TabID, by closer: TerminalCloser) {
        if let active = activeFloat, active.tab == tab {
            cancelPendingOpen()
            activeFloat = nil
            active.overlay.removeFromSuperview()
            if active.spec != nil { release(active.surface, by: closer) }
        }
        for key in Array(liveFloats.keys) where liveFloats[key]?.tab == tab {
            liveFloats.removeValue(forKey: key).map { release($0.surface, by: closer) }
        }
        onStateChanged?()
    }

    // Scratch is kept for its tab, but a tool float ends with the app, and a detach would leave a served one running.
    func endToolFloats() {
        for (key, live) in liveFloats where live.spec.id != ToolFloat.scratch.id { discard(key, by: .agent) }
        if let active = activeFloat, active.spec?.persist == .ephemeral { release(active.surface, by: .agent) }
    }

    func shutdown(by closer: TerminalCloser) {
        cancelPendingOpen()
        activeFloat?.overlay.removeFromSuperview()
        if let active = activeFloat, active.spec != nil { release(active.surface, by: closer) }
        activeFloat = nil
        dismissingOverlay?.removeFromSuperview()
        dismissingOverlay = nil
        for id in Array(liveFloats.keys) { discard(id, by: closer) }
    }

    var shownTarget: (surface: TerminalSurface, host: TerminalModeHost)? {
        guard let active = activeFloat else { return nil }
        return (active.surface, active.overlay)
    }

    private func relay(_ s: TerminalSurface, _ event: SurfaceEvent) {
        guard let active = activeFloat, s === active.surface else { return }
        onSurfaceEvent?(s, event)
    }
    func surface(_ s: TerminalSurface, wantsToOpenRemoteFile link: RemoteFileLink) { relay(s, .openRemoteFile(link)) }
    func surface(_ s: TerminalSurface, wantsToOpenRemotePage link: RemoteWebLink) { relay(s, .openRemotePage(link)) }
    func surface(_ s: TerminalSurface, heldLink link: HeldLink) { relay(s, .heldLink(link)) }
    func surface(_ s: TerminalSurface, scrollPositionDidChange position: TerminalScrollPosition) {
        relay(s, .scrollPosition(position))
    }
    func surfaceSelectionDidChange(_ s: TerminalSurface) {
        relay(s, .selectionChanged)
    }
    func surfaceWantsFocus(_ s: TerminalSurface) {
        if s === activeFloat?.surface { refocus() }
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
        if activeFloat?.surface === s { refreshHeader() }
    }

    func surface(_ s: TerminalSurface, backgroundDidChange color: TerminalColor) {
        guard let active = activeFloat, s === active.surface else { return }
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
        activeFloat.flatMap { s === $0.surface && shownPane != nil ? $0.overlay.header : nil }
    }

    func surface(_ s: TerminalSurface, hoveredLinkDidChange url: String?) {
        guard let active = activeFloat, s === active.surface else { return }
        LinkPreviewPresenter.shared.update(url, near: active.overlay)
    }

    func surfaceDidExit(_ s: TerminalSurface, code: Int32?) {
        onSurfaceExited?(s)
        if let active = activeFloat, s === active.surface {
            activeFloat = nil
            removeEntry(forSurface: s)
            active.overlay.animateOut { active.overlay.removeFromSuperview() }
            release(active.surface, by: .agent)
            restoreFocus()
            onStateChanged?()
            return
        }
        if removeEntry(forSurface: s) {
            release(s, by: .agent)
            onStateChanged?()
        }
    }

    func surfaceDidFailToStart(_ s: TerminalSurface) {
        guard let id = idBySurface[ObjectIdentifier(s)], float(of: id) != nil else { return }
        let descriptor = activeFloat?.surface === s ? "This tool float" : "A background tool float"
        onRequestToast?(TabController.surfaceFailedToast(descriptor: descriptor))
        surfaceDidExit(s, code: nil)
    }
}
