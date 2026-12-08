import AppKit
import AppLog
import TabKit
import TerminalKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var windows: [WindowController] = []
    private let worktreeRemovals = WorktreeRemovalTracker()
    private let paneWaits = PaneWaits()
    private let paneDrafts = PaneDrafts()
    private let serverAgents = ServerAgents()
    private let windowlessAsks = WindowlessAsks(
        post: { AgentNotifier.shared.notify(.terminal($0.address), title: $0.title, body: $0.body) },
        clear: { AgentNotifier.shared.clear(.terminal($0)) })
    private let windowFrames: WindowFrameMemory
    private let layoutViews: LayoutViewMemory
    private let launchedPaneExits = LaunchedPaneExits()
    private let claudeSetupOffer = ClaudeSetupOffer()
    private let piSetupOffer = PiSetupOffer()
    private lazy var retiredSessionPersistence = RetiredSessionPersistenceNotice { [weak self] toast in
        guard let window = self?.keyController() else { return false }
        window.showToast(toast)
        return true
    }
    private var controlResponder: ControlResponder?
    private let keys = KeyInterceptor()
    private var navSocket: NavSocketServer?
    private var controlSocket: ControlServer?
    private var quitConfirmPending = false
    var terminalServer: TerminalServer? {
        didSet {
            terminalServer?.onAddressesChanged = { [weak self] in
                self?.layoutRecorder?.layoutChanged()
                self?.landWindowlessFocus()
            }
            terminalServer?.onTerminalsAppeared = { [weak self] in self?.placeAppearedTerminals() }
            terminalServer?.onProgramStatusesChanged = { [weak self] in
                guard let self, let server = self.terminalServer else { return }
                self.serverAgents.update(server.programStatuses)
                self.menuBar?.refresh()
            }
        }
    }
    private var flavorInstances: FlavorInstances?
    // Made once the launch has restored the last layout, so its first write never replaces one not yet read.
    private var layoutRecorder: LayoutRecorder?
    private var layoutVersion: UInt64?
    // The quit write never holds the quit longer than this.
    private static let quitLayoutBudget: TimeInterval = 1
    // Past this the launch opens a fresh window, which a later layout replaces unless it was used.
    static let layoutLoadBudget: TimeInterval = 2
    var layoutLoadClock: MainClock = TimerClock()
    // A load that failed is tried again on this schedule, its last delay repeating, and the layout is not recorded
    // until one answers, so a server that is slow to come up never has its saved layout overwritten.
    nonisolated static let layoutLoadRetryDelays: [TimeInterval] = [1, 2, 5, 10, 30]
    private var isAwaitingLayout = false
    private var isListingTerminals = false
    private var listsTerminalsAgain = false
    private weak var freshLaunchWindow: WindowController?
    private var freshLaunchFrame = NSRect.zero
    private var isQuitting = false
    private var endsProgramsAtQuit = false
    // Quit and End Programs confirms in a window, so with none open it asks in the first one that opens.
    private var asksToEndProgramsOnOpen = false
    private var isRestoringLayout = false
    // A menu bar choice waits for the first window a reopen shows: the restored layout, or the fresh one a failed load opens.
    private var pendingReveal: (() -> Void)?
    // Finished on the last window's close: quit and a reopen wait for its write.
    private var lastWindowRecorder: LayoutRecorder?
    private var menuBar: MenuBarPresence?
    // The last window's workspaces as it closed, which name the menu bar's rows while no window is open.
    private var windowlessLayout: [LayoutDocument.Workspace] = []
    private var menuBarAgentAges = MenuBarAgentAges()
    private var updateController: UpdateController?
    #if DEBUG
        private var updateSimulator: UpdateSimulator?
        private weak var keyTargetForTesting: (any KeyTarget)?
    #endif
    private let hostProbe = SSHHostProbe(center: .shared)
    private lazy var keepAwake = KeepAwake(
        power: IOKitPowerAssertions(), battery: IOKitBatterySource(), clock: TimerClock(),
        settings: { KeepAwake.Settings(GeneralConfig.current) },
        activeCount: { [weak self] in self?.activeAgentCount() ?? 0 })

    private lazy var configApplier = ConfigApplier(
        sinks: ConfigApplier.Sinks(
            setKeymap: { [weak self] map in self?.keys.setKeymap(map) },
            reportBackendShadow: { [weak self] in self?.reportBackendShadow() },
            applyMotion: { MotionConfig.apply($0) },
            announceDiagnostics: { [weak self] content, scope in
                guard let self else { return false }
                return WindowController.deliverConfigDiagnosticsNotice(
                    content, landingScope: scope, to: self.keyController(),
                    replacingAcross: self.windows)
            },
            retractDiagnostics: { [weak self] in
                for window in self?.windows ?? [] { window.dismissConfigDiagnosticsToast() }
            },
            announceConflicts: { [weak self] conflicts in
                guard let self else { return false }
                return WindowController.deliverConflictNotices(
                    conflicts, to: self.keyController(), replacingAcross: self.windows)
            },
            retractConflicts: { [weak self] in
                for window in self?.windows ?? [] { window.dismissConflictToasts() }
            },
            applyAutoCheckSetting: { [weak self] in self?.updateController?.applyAutoCheckSetting() },
            applyMenuBarSetting: { [weak self] in self?.menuBar?.showsWithWindows = $0 },
            publishTheme: { ThemePublisher.publish() }))

    init(windowFrames: WindowFrameMemory = WindowFrameMemory(), layoutViews: LayoutViewMemory = LayoutViewMemory()) {
        self.windowFrames = windowFrames
        self.layoutViews = layoutViews
        super.init()
        AgentNotifier.shared.onActivate = { [weak self] target in self?.activate(target) }
    }

    /// The menu goes up before the config load, which reads `NSApp.mainMenu` for the chords it protects.
    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.fileSink = .standard(flavor: SocketFlavor.current)

        worktreeRemovals.onChanged = { [weak self] change in
            if case .removed(let path) = change { GitRepoStatus.forgetWorktree(at: path) }
            for window in self?.windows ?? [] { window.worktreeRemovalsChanged(change) }
        }

        UserDefaults.standard.register(defaults: ["ApplePressAndHoldEnabled": false])

        MainMenu.install()

        AppConfig.loadAtLaunch()
        terminalServer = ServerIdentity.current()
        flavorInstances = FlavorInstances.forCurrentFlavor()
        MotionConfig.apply(GeneralConfig.current.reduceMotion)
        hostProbe.start(hosts: GeneralConfig.current.sshHostAliases)
        ConfigLoader.loadWorkspaces { GitRepoStatus.refreshWorktrees($0.map(\.path)) { _, _ in } }
        SSHSocketSweep.start()
        WorktreeServerSessions.sweepAtLaunch(recording: ServerIdentity.session(flavor: SocketFlavor.current))

        if GeneralConfig.current.debug { Log.isVerbose = true }
        Log.info("ZenTerm launched v\(AppVersion.current)", category: .app)

        keepAwake.onRelease = { [weak self] release in
            guard let self else { return }
            let panes = self.keepAwake.paneHolds.count
            self.keyController()?.showToast(WindowController.keepAwakeEndedToast(release, panesHolding: panes))
        }
        paneWaits.onPendingChanged = { [weak self] in self?.keepAwake.activityChanged() }
        // swiftlint:disable:next discarded_notification_center_observer - lives as long as the app
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.keepAwake.didWake() }
        }

        if UpdateController.isSupported {
            updateController = UpdateController(keyController: { [weak self] in self?.keyController() })
        }
        #if DEBUG
            if updateController == nil {
                updateSimulator = UpdateSimulator(announce: { [weak self] in self?.keyController()?.showToast($0) })
            }
            if let icon = Self.devIcon(for: Bundle.main.bundleURL) { NSApp.applicationIconImage = icon }
        #endif

        let socket = NavSocketServer { command in
            switch command {
            case .focus(let token, let dir): NavRegistry.shared.route(focus: token, dir)
            case .setVim(let token, let presence):
                NavRegistry.shared.setVim(token: token, presence != .off)
            }
        }
        socket.start()
        navSocket = socket

        let responder = makeControlResponder()
        controlResponder = responder
        let control = ControlServer { responder.respond(to: $0, hangup: $1, reply: $2) }
        control.start()
        controlSocket = control
        NavRegistry.shared.recordsIssuedTokens = socket.holdsFlavorPath || control.holdsFlavorPath
        ownsServerTerminals = socket.holdsFlavorPath || control.holdsFlavorPath

        menuBar = MenuBarPresence(
            showsWithWindows: GeneralConfig.current.menuBarWithWindows,
            load: { [weak self] in await self?.menuBarContents() },
            choose: { [weak self] target in self?.choose(target) })
        openLaunchWindows()
        configApplier.surfaceConfigNotices()
        retiredSessionPersistence.readConfig(at: ConfigLoader.defaultRoot.appendingPathComponent("config"))
        ThemePublisher.publish()

        wireKeys()
        keys.start()

        AgentNotifier.shared.installDelegate()
        serverAgents.onChange = { [weak self] in self?.serverAgentsChanged() }

        // swiftlint:disable:next discarded_notification_center_observer - lives as long as the app
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                for window in self?.windows ?? [] { window.clearActiveTabNotification() }
            }
        }

        // swiftlint:disable:next discarded_notification_center_observer - lives as long as the app
        NotificationCenter.default.addObserver(
            forName: .configDidChange, object: nil, queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self else { return }
                let change = ConfigChange.from(note)
                self.configApplier.apply(change)
                if change.contains(.sshHosts) {
                    self.hostProbe.setHosts(GeneralConfig.current.sshHostAliases)
                }
                if change.contains(.keepAwake) { self.keepAwake.settingsChanged() }
            }
        }

        updateController?.start()

        NSApp.activate(ignoringOtherApps: true)
    }

    private func wireKeys() {
        keys.onReservedChord = { [weak self] chord in self?.route(chord, in: self?.keyTarget()) }
        keys.onKeyToFocus = { [weak self] event in self?.keyTarget()?.keyReachedFocus(event) }
        keys.passThroughGuard = { [weak self] chord, action in
            let firstResponder = NSApp.keyWindow?.firstResponder
            guard let target = self?.keyTarget() else {
                return TextEditingChords.owns(chord, firstResponder: firstResponder)
                    || PickerChordGuard.shouldPassThrough(
                        action: action, repoPickerIsOpen: false, sidebarHasFocus: false)
            }
            return target.passesThrough(chord, as: action, firstResponder: firstResponder)
        }
        keys.onModifierChange = { [weak self] event in
            for window in self?.windows ?? [] { window.modifiersDidChange(event) }
        }
        keys.setKeymap(GeneralConfig.current.keymap)
    }

    private func route(_ chord: KeyInterceptor.ReservedChord, in target: (any KeyTarget)?) {
        target?.markUsed()
        if case .newWindow = chord, windows.isEmpty { return reopenWindows() }
        if case .newWindow = chord {
            if let target, target.isModalOverlayOpen || target.isConfirmOpen { return }
            newWindow(
                initialCWD: ShellLaunch.newSessionCWD(focused: target?.sessionCWD),
                atLaunch: false)
            return
        }
        if case .reloadConfig = chord {
            AppConfig.reload(force: true)
            return
        }
        if case .checkForUpdates = chord {
            guard let updateController else {
                target?.showToast(UpdateController.inertNotice)
                return
            }
            updateController.checkForUpdates()
            return
        }
        if case .keepAwake = chord, keepAwake.hold != nil { return }
        if let start = Self.keepAwakeStart(for: chord) {
            if let refusal = keepAwake.start(start.until, keepsDisplayOn: start.display) {
                target?.showToast(WindowController.keepAwakeRefusedToast(refusal))
            }
            return
        }
        if case .turnOffKeepAwake = chord {
            keepAwake.turnOff()
            return
        }
        switch chord {
        case .increaseFontSize, .decreaseFontSize, .resetFontSize:
            if let target, target.isModalOverlayOpen || target.isConfirmOpen { return }
            switch chord {
            case .increaseFontSize: applyFontSize(showingOn: target) { SessionFontSize.step(by: 1) }
            case .decreaseFontSize: applyFontSize(showingOn: target) { SessionFontSize.step(by: -1) }
            default: applyFontSize(showingOn: target) { SessionFontSize.reset() }
            }
        default: target?.handle(chord)
        }
    }

    static func keepAwakeStart(
        for chord: KeyInterceptor.ReservedChord
    ) -> (until: KeepAwake.Until?, display: Bool?)? {
        switch chord {
        case .keepAwake: return (.turnedOff, nil)
        case .keepAwakeUntilAgentsFinish: return (.agentsFinish, nil)
        case .keepAwakeForOneHour: return (.duration(60 * 60), nil)
        case .keepAwakeWithDisplay: return (nil, true)
        default: return nil
        }
    }

    private func activeAgentCount() -> Int {
        windows.reduce(into: paneWaits.waitedSurfaces) { $0.formUnion($1.workingAgents) }.count
    }

    /// App-global because libghostty applies its own font-size binds to the focused surface alone.
    private func applyFontSize(showingOn target: (any KeyTarget)?, _ move: () -> Void) {
        let before = SessionFontSize.points
        move()
        if SessionFontSize.points != before {
            for window in windows { window.applySessionFontSize() }
        }
        target?.showFontSize(SessionFontSize.display)
    }

    private func activate(_ target: AgentNotifier.Target) {
        switch target {
        case .tab(let windowID, let tabID):
            if windows.isEmpty { return reopenWindows() }
            guard let wc = windows.first(where: { $0.windowID == windowID }) else { return }
            NSApp.activate(ignoringOtherApps: true)
            wc.window.makeKeyAndOrderFront(nil)
            wc.selectTab(tabID)
        case .terminal(let address):
            windowlessAsks.focus(address, at: Date())
            if windows.isEmpty { return reopenWindows() }
            NSApp.activate(ignoringOtherApps: true)
            landWindowlessFocus()
            windowlessAsks.dropFocus()
        }
    }

    private func landWindowlessFocus() {
        guard let server = terminalServer else { return }
        windowlessAsks.land(at: Date()) { address in
            guard let wc = windows.first(where: { $0.reveal(surfaceWhere: { server.address(of: $0) == address }) })
            else {
                return false
            }
            NSApp.activate(ignoringOtherApps: true)
            wc.window.makeKeyAndOrderFront(nil)
            return true
        }
    }

    private func serverAgentsChanged() {
        menuBar?.agentsChanged(anyWaiting: !serverAgents.waiting.isEmpty)
        windowlessAsks.agentsChanged(
            serverAgents, windowless: windows.isEmpty,
            pushes: AgentNotifier.shouldPushNotification(
                appActive: NSApp.isActive, enabled: GeneralConfig.current.agentNotifications))
    }

    static func window(
        holding path: URL, among windows: [WindowController], asking: WindowController?
    ) -> WindowController? {
        windows.first { $0 !== asking && $0.holdsWorkspace(at: path) }
    }

    private func otherWindow(holding path: URL, asking: WindowController?) -> WindowController? {
        Self.window(holding: path, among: windows, asking: asking)
    }

    private static func bringForward(_ wc: WindowController) {
        NSApp.activate(ignoringOtherApps: true)
        if wc.window.isMiniaturized { wc.window.deminiaturize(nil) }
        wc.window.makeKeyAndOrderFront(nil)
    }

    private func keyTarget() -> (any KeyTarget)? {
        #if DEBUG
            if let keyTargetForTesting { return keyTargetForTesting }
        #endif
        return keyController()
    }

    private func keyController() -> WindowController? {
        guard let key = NSApp.keyWindow else { return Self.frontmost(of: windows, in: NSApp.orderedWindows) }
        return windows.first { $0.window === key }
    }

    private func controlTarget() -> WindowController? {
        Self.controlTarget(of: windows, key: NSApp.keyWindow, in: NSApp.orderedWindows)
    }

    static func controlTarget(
        of controllers: [WindowController], key: NSWindow?, in ordered: [NSWindow]
    ) -> WindowController? {
        controllers.first { $0.window === key } ?? frontmost(of: controllers, in: ordered)
    }

    static func frontmost(of controllers: [WindowController], in ordered: [NSWindow]) -> WindowController? {
        ordered.lazy.compactMap { window in controllers.first { $0.window === window } }.first ?? controllers.first
    }

    private func makeControlResponder() -> ControlResponder {
        ControlResponder(
            windows: { [weak self] in self?.windows ?? [] }, keyWindow: { [weak self] in self?.controlTarget() },
            bringForward: { Self.bringForward($0) },
            isInFront: { NSApp.isActive && $0.window.isKeyWindow }, worktreeRemovals: worktreeRemovals,
            runAction: { [weak self] in self?.route($0, in: self?.controlTarget()) }, paneWaits: paneWaits,
            paneDrafts: paneDrafts, launchedPaneExits: launchedPaneExits, keepAwake: keepAwake)
    }

    private func reportBackendShadow() {
        guard let surface = windows.lazy.compactMap({ $0.anyTerminalSurface }).first else { return }
        BackendShadow.report(assembled: GeneralConfig.current.keymap, probe: { surface.disposition(of: $0) })
    }

    // A second instance of the flavor shares its server session, and the first one shows those terminals and
    // owns the layout document.
    private var ownsServerTerminals = true

    private func openLaunchWindows() {
        guard let server = terminalServer, ownsServerTerminals else {
            newWindow(initialCWD: nil, atLaunch: true)
            retiredSessionPersistence.launchWindowsOpened()
            reportBackendShadow()
            return
        }
        restoreLayout(
            load: { try await server.loadDocument(named: LayoutDocument.name).json },
            terminals: { try await server.relaunchTerminals() },
            removed: { await server.removedTerminals(among: $0) },
            budget: Self.layoutLoadBudget)
    }

    private enum LayoutLoad {
        case failed
        case loaded(LayoutRestore, storedSchema: Int?)
    }

    private func restoreLayout(
        load: @escaping () async throws -> Data?, terminals: @escaping () async throws -> RelaunchTerminals,
        removed: @escaping @Sendable (Set<String>) async -> Set<String>,
        budget: TimeInterval, retryDelays: [TimeInterval] = AppDelegate.layoutLoadRetryDelays,
        then restored: @escaping () -> Void = {}
    ) {
        let started = Date()
        pendingReveal = restored
        isAwaitingLayout = true
        isRestoringLayout = true
        _ = layoutLoadClock.schedule(after: budget) { [weak self] in
            guard let self, self.isAwaitingLayout, !self.isQuitting else { return }
            self.isAwaitingLayout = false
            Log.info("layout document still loading after \(budget) s, opening a fresh window", category: .workspace)
            self.openFreshLaunchWindow()
            self.revealOnce()
            self.launchWindowsOpened()
        }
        let views = layoutViews.saved
        Task { [weak self] in
            var attempt = 0
            var storedSchema: Int?
            while true {
                let outcome = await Self.layoutRestore(
                    load: load, terminals: terminals, removed: removed, views: views)
                let elapsed = Int(Date().timeIntervalSince(started) * 1000)
                Log.info("layout document load took \(elapsed) ms", category: .workspace)
                guard let self, !self.isQuitting else { return }
                let inTime = self.isAwaitingLayout
                self.isAwaitingLayout = false
                if case .loaded(_, let schema) = outcome { storedSchema = schema }
                if case .loaded(let restore, _) = outcome, !restore.windows.isEmpty {
                    for window in restore.windows {
                        self.newWindow(initialCWD: nil, atLaunch: inTime, restoring: window)
                    }
                } else if inTime {
                    self.openFreshLaunchWindow()
                    self.revealOnce()
                }
                if case .loaded(let restore, _) = outcome {
                    self.place(restore)
                    if !restore.windows.isEmpty { self.closeFreshLaunchWindowIfUntouched() }
                }
                if inTime { self.launchWindowsOpened() }
                if case .loaded = outcome { self.revealOnce() }
                guard case .failed = outcome, !retryDelays.isEmpty else { break }
                let delay = retryDelays[min(attempt, retryDelays.count - 1)]
                attempt += 1
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            self?.startRecordingLayout(storedSchema: storedSchema)
            self?.asksToEndProgramsOnOpen = false
        }
    }

    private func revealOnce() {
        let reveal = pendingReveal
        pendingReveal = nil
        reveal?()
    }

    // The launch's own announcement finds no window to show in, since these open after the load.
    private func launchWindowsOpened() {
        configApplier.surfaceConfigNotices()
        retiredSessionPersistence.launchWindowsOpened()
        reportBackendShadow()
    }

    private func openFreshLaunchWindow() {
        newWindow(initialCWD: nil, atLaunch: true)
        freshLaunchWindow = windows.last
        freshLaunchFrame = windows.last?.window.frame ?? .zero
    }

    // Runs after the orphans are placed, so a fresh window that took one stays.
    private func closeFreshLaunchWindowIfUntouched() {
        guard let fresh = freshLaunchWindow, windows.contains(where: { $0 === fresh }), fresh.isUntouched,
            fresh.window.frame == freshLaunchFrame
        else { return }
        Log.info("closing the untouched fresh window the late layout replaces", category: .workspace)
        fresh.window.close()
        configApplier.resurfaceConfigNotices()
        retiredSessionPersistence.windowHoldingItClosed()
    }

    private static func layoutRestore(
        load: @escaping () async throws -> Data?, terminals: @escaping () async throws -> RelaunchTerminals,
        removed: @escaping @Sendable (Set<String>) async -> Set<String>, views: LayoutViewMemory.Saved
    ) async -> LayoutLoad {
        let data: Data?
        let listed: RelaunchTerminals
        do {
            async let loaded = load()
            async let listing = terminals()
            (data, listed) = try await (loaded, listing)
        } catch {
            Log.warning("layout document not loaded, trying again: \(error)", category: .workspace)
            return .failed
        }
        let (restore, storedSchema) = await restore(
            from: data, listed: listed, removed: removed, views: views, configRoot: ConfigLoader.defaultRoot)
        return .loaded(restore, storedSchema: storedSchema)
    }

    @concurrent
    private static func restore(
        from data: Data?, listed: RelaunchTerminals, removed: @escaping @Sendable (Set<String>) async -> Set<String>,
        views: LayoutViewMemory.Saved, configRoot: URL
    ) async -> (LayoutRestore, storedSchema: Int?) {
        var document = LayoutDocument(workspaces: [])
        var storedSchema: Int?
        switch data.map(LayoutDocument.read) {
        case .document(let read)?:
            document = read
            storedSchema = read.schema
            if read.workspaces.isEmpty { Log.info("layout document holds no workspaces", category: .workspace) }
        case .newer(let schema)?: storedSchema = schema
        case .unreadable?: break
        case nil: Log.info("no layout document to restore", category: .workspace)
        }
        let gone = await removed(LayoutRestore.addressesMissing(from: listed, in: document))
        let restore = LayoutRestore(
            document: document, live: listed.live, endedForGood: listed.endedForGood, removed: gone,
            core: listed.core, views: views.windows(in: document),
            configs: ConfigLoader.loadWorkspacesBlocking(configRoot: configRoot))
        return (restore, storedSchema)
    }

    @concurrent
    private static func orphans(among live: [LiveTerminal], configuredFolders folders: [UUID: URL]) async
        -> [LayoutRestore.Orphan]
    {
        LayoutRestore.orphans(among: live, configuredFolders: folders)
    }

    // A pane opened while the load ran late holds its token already, and the listing finds its terminal too.
    private func place(_ restore: LayoutRestore) {
        placeOrphans(restore.orphans)
        adoptScratch(restore.scratchByTab, endingStray: restore.strayScratch)
        for address in restore.closedWithTab where terminalServer?.isShowing(address) == false {
            Log.info("ending terminal \(address), whose tab closed with its last pane", category: .workspace)
            terminalServer?.end(address)
        }
    }

    private func placeOrphans(_ found: [LayoutRestore.Orphan]) {
        let orphans = found.filter(isUnshown)
        guard !orphans.isEmpty else { return }
        Log.info("placing \(orphans.count) running terminals no pane shows", category: .workspace)
        for orphan in orphans {
            let recovered = windows.first { $0.holdsRecoveredWorkspace } ?? windows.first
            let placed =
                windows.contains { $0.adopt(orphan, into: .itsTab) }
                || windows.contains { $0.adopt(orphan, into: .itsWorkspace) }
                || (orphan.terminal.pane == nil
                    ? recovered?.adopt(orphan, into: .recoveredWorkspace) == true
                    : windows.first?.adopt(orphan, into: .activeWorkspace) == true)
            if !placed { Log.warning("no window to place a running terminal in", category: .workspace) }
        }
    }

    // A pane that holds the token, shows the address or waits to reattach to it has the terminal already.
    private func isUnshown(_ orphan: LayoutRestore.Orphan) -> Bool {
        guard let address = orphan.terminal.terminal else { return false }
        if terminalServer?.isShowing(address) == true || terminalServer?.isWithheld(address) == true { return false }
        if windows.contains(where: { $0.awaitsReattach(to: address) }) { return false }
        return orphan.terminal.pane.map { !NavRegistry.shared.isLive(token: $0) } ?? true
    }

    // Another instance's panes run in this session too, so nothing is placed while one runs.
    private var placesAppearedTerminals: Bool { !isQuitting && flavorInstances?.isOnlyInstance ?? true }

    // The server's events say when to look and its list says what runs, so a missed or repeated event costs nothing.
    private func placeAppearedTerminals() {
        guard let server = terminalServer, ownsServerTerminals, layoutRecorder != nil, placesAppearedTerminals
        else { return }
        guard !isListingTerminals else {
            listsTerminalsAgain = true
            return
        }
        isListingTerminals = true
        let folders = Dictionary(windows.flatMap(\.configuredFolders)) { first, _ in first }
        Task { [weak self] in
            var orphans: [LayoutRestore.Orphan] = []
            do {
                let live = try await server.liveTerminals()
                orphans = await Self.orphans(among: live, configuredFolders: folders)
            } catch {
                Log.warning("running terminals not listed, so none is placed: \(error)", category: .workspace)
            }
            guard let self else { return }
            self.isListingTerminals = false
            if self.placesAppearedTerminals { self.placeOrphans(orphans) }
            guard self.listsTerminalsAgain else { return }
            self.listsTerminalsAgain = false
            self.placeAppearedTerminals()
        }
    }

    // Runs after the orphans, since an orphan can open the tab a Scratch belongs to.
    private func adoptScratch(_ scratch: [UUID: String], endingStray stray: [String]) {
        var ending = stray
        for (tab, address) in scratch where !windows.contains(where: { $0.adoptScratch(address, forTab: tab) }) {
            ending.append(address)
        }
        for address in ending where terminalServer?.isShowing(address) == false {
            Log.info("ending scratch terminal \(address), which no tab takes after a relaunch", category: .workspace)
            terminalServer?.end(address)
        }
    }

    private func startRecordingLayout(storedSchema: Int?) {
        isRestoringLayout = false
        guard let terminalServer, layoutRecorder == nil else { return }
        lastWindowRecorder = nil
        layoutRecorder = makeLayoutRecorder(terminalServer, storedSchema: storedSchema)
        layoutRecorder?.layoutChanged()
        placeAppearedTerminals()
    }

    private func newWindow(initialCWD: URL?, atLaunch: Bool, restoring: LayoutRestore.Window? = nil) {
        let offset = CGFloat(windows.count) * 28
        let rect = NSRect(x: 0, y: 0, width: 900, height: 560).offsetBy(dx: offset, dy: -offset)
        let wc = WindowController(
            contentRect: rect, initialCWD: initialCWD, terminalServer: terminalServer,
            sidebarDocked: restoring?.sidebarDocked)
        wc.keybindCapturer = keys
        wc.keyModeHost = keys
        wc.onAppGlobalCommand = { [weak self] chord in self?.route(chord, in: self?.keyController()) }
        wc.worktreeRemovals = worktreeRemovals
        wc.paneWaits = paneWaits
        wc.launchedPaneExits = launchedPaneExits
        wc.keepAwake = keepAwake
        wc.frameMemory = windowFrames
        wc.updateFlow = updateFlow
        wc.onWorkingAgentsChanged = { [weak self] in self?.keepAwake.activityChanged() }
        wc.paneDrafts = paneDrafts
        wc.claudeSetupOffer = claudeSetupOffer
        wc.piSetupOffer = piSetupOffer
        wc.onHelperNote = { [weak self] in self?.controlResponder?.tell($0) }
        wc.onClosedByRemovalAtPath = { [weak self, weak wc] path in
            self?.windows.reduce(ClosedByRemoval()) {
                $0.adding($1.closedByRemoval(atPath: path), isThisWindow: $1 === wc)
            } ?? ClosedByRemoval()
        }
        wc.openWorkspacesElsewhere = { [weak self, weak wc] in
            self?.windows.filter { $0 !== wc }.flatMap { $0.runningWorkspaces() } ?? []
        }
        wc.onOpenWorkspacesChanged = { [weak self, weak wc] in
            for window in self?.windows.filter({ $0 !== wc }) ?? [] { window.refreshOpenPicker() }
        }
        wc.revealWorkspaceElsewhere = { [weak self, weak wc] window, id in
            guard
                let other = self?.windows.first(where: { $0 !== wc && $0.windowID == window }),
                other.holdsWorkspace(id)
            else { return false }
            Self.bringForward(other)
            other.activateWorkspace(id)
            return true
        }
        wc.appWindows = { [weak self] in self?.windows ?? [] }
        wc.onLayoutChanged = { [weak self] in
            self?.layoutRecorder?.layoutChanged()
            self?.menuBar?.refresh()
        }
        wc.isWorkspaceOpenInAnotherWindow = { [weak self, weak wc] path in
            self?.otherWindow(holding: path, asking: wc) != nil
        }
        wc.revealWorkspaceInAnotherWindow = { [weak self, weak wc] path in
            guard let other = self?.otherWindow(holding: path, asking: wc) else { return false }
            Self.bringForward(other)
            other.activateWorkspace(at: path)
            return true
        }
        wc.revealHostInAnotherWindow = { [weak self, weak wc] host in
            guard let other = self?.windows.first(where: { $0 !== wc && $0.holdsHost(host) }) else { return false }
            Self.bringForward(other)
            other.activate(host)
            return true
        }
        wc.hostSessionInAnyWindow = { [weak self] host in
            self?.windows.lazy.compactMap { $0.session(of: host) }.first
        }
        if let frame = restoring?.frame {
            wc.window.setFrameWithinLimits(frame, animate: false)
        } else if atLaunch || restoring != nil {
            if let remembered = windowFrames.frame {
                wc.window.setFrameWithinLimits(remembered, animate: false)
            } else {
                wc.window.center()
            }
        }
        wc.serverKeepingWorkOnClose = { [weak self, weak wc] in wc.flatMap { self?.serverKeepingWork(closing: $0) } }
        wc.onWillTearDown = { [weak self, weak wc] in wc.map { self?.keepWork(ofClosing: $0) } }
        wc.onClosed = { [weak self, weak wc] in
            guard let self, let wc else { return }
            self.windows.removeAll { $0 === wc }
            self.layoutRecorder?.layoutChanged()
            self.keepAwake.activityChanged()
            if self.windows.isEmpty, !self.isQuitting {
                self.menuBar?.windowsChanged(anyOpen: false)
                self.windowlessAsks.dropFocus()
            }
        }
        let endsWindowless = menuBar?.isWindowless == true
        windows.append(wc)
        menuBar?.windowsChanged(anyOpen: true)
        if let restoring { wc.restore(restoring.workspaces, active: restoring.activeWorkspace) }
        wc.mountAndStart()
        wc.window.makeKeyAndOrderFront(nil)
        if endsWindowless { configApplier.resurfaceConfigNotices() }
        if asksToEndProgramsOnOpen {
            asksToEndProgramsOnOpen = false
            DispatchQueue.main.async { self.quitAndEndPrograms(nil) }
        }
    }

    /// No `windows.first` fallback: the Edit items stay enabled, so ⌘V would paste into a minimised shell.
    private func editVerbTarget() -> WindowController? {
        guard NSApp.keyWindow != nil else { return nil }
        return keyController()
    }
    @objc func copy(_ sender: Any?) {
        editVerbTarget()?.copy(sender)
    }
    @objc func paste(_ sender: Any?) {
        editVerbTarget()?.paste(sender)
    }
    @objc func selectAll(_ sender: Any?) {
        editVerbTarget()?.selectAll(sender)
    }

    /// Passes `AppVersion` because the About panel reads only `Info.plist`, which a `swift run` build lacks.
    @objc func showAbout(_ sender: Any?) {
        var options: [NSApplication.AboutPanelOptionKey: Any] = [.applicationVersion: AppVersion.current]
        if let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String {
            options[.version] = build
        }
        NSApp.orderFrontStandardAboutPanel(options: options)
    }

    @objc func showAcknowledgements(_ sender: Any?) {
        AcknowledgementsWindow.shared.show()
    }

    #if DEBUG
        private static let devIconSide: CGFloat = 512

        // A `.build` binary has no bundle icon, so macOS shows a folder in the Dock and on the notes page.
        static func devIcon(for bundleURL: URL) -> NSImage? {
            guard bundleURL.pathExtension != "app", let mark = BrandMark.image("origami") else { return nil }
            let tint = Theme.current.chrome.accent.nsColor
            return NSImage(size: NSSize(width: devIconSide, height: devIconSide), flipped: false) { rect in
                mark.draw(in: rect)
                tint.set()
                rect.fill(using: .sourceAtop)
                return true
            }
        }

        @objc func showComponentGallery(_ sender: Any?) {
            ComponentGalleryWindow.shared.show()
        }

        @objc func simulateUpdate(_ sender: NSMenuItem) {
            guard let scenario = UpdateSimulator.Scenario(rawValue: sender.tag) else { return }
            guard let updateSimulator else {
                return Log.info("update simulator off: this build checks a real feed", category: .update)
            }
            updateSimulator.run(scenario)
        }
    #endif

    private var updateFlow: UpdateFlow? {
        #if DEBUG
            if let updateSimulator { return updateSimulator.flow }
        #endif
        return updateController?.flow
    }

    @objc func exportDiagnostics(_ sender: Any?) {
        keyController()?.exportDiagnostics()
    }

    @objc func reportAnIssue(_ sender: Any?) {
        keyController()?.openReportIssue()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard windows.isEmpty else { return true }
        reopenWindows()
        return false
    }

    private func serverKeepingWork(closing wc: WindowController) -> TerminalServer? {
        guard
            LastWindowClose.keepsWork(
                closing: wc, open: windows, isQuitting: isQuitting, ownsServerTerminals: ownsServerTerminals,
                isRecordingLayout: layoutRecorder != nil)
        else { return nil }
        return WorktreeServerSessions.serverKeptByQuit(
            terminalServer, build: ServerIdentity.build, bundleURL: Bundle.main.bundleURL,
            session: ServerIdentity.session(flavor: SocketFlavor.current),
            isOnlyInstance: flavorInstances?.isOnlyInstance ?? false)
    }

    // The layout is captured while the window still holds its panes, and the panes detach before the teardown.
    private func keepWork(ofClosing wc: WindowController) {
        guard let server = serverKeepingWork(closing: wc) else { return }
        LastWindowNotice.shared.closed(
            keepingPrograms: wc.allTerminalSurfaces.contains { $0.isBusy && server.serves($0) })
        layoutRecorder?.finish(within: Self.quitLayoutBudget) {}
        lastWindowRecorder = layoutRecorder
        layoutRecorder = nil
        windowlessLayout = wc.layout(address: { server.address(of: $0) })
        menuBarAgentAges.lastWindowClosed(serverAgents.records)
        server.detach(wc.allTerminalSurfaces)
    }

    // Nil when the server cannot answer, so the menu keeps what it last showed.
    private func menuBarContents() async -> MenuBarContents? {
        guard let server = terminalServer, ownsServerTerminals else { return .nothingRunning }
        guard let live = try? await server.liveTerminals() else { return nil }
        let reports = menuBarAgentAges.reports(serverAgents.records, now: Date(), windowOpen: !windows.isEmpty)
        let layout =
            windows.isEmpty ? windowlessLayout : windows.flatMap { $0.layout(address: { server.address(of: $0) }) }
        return MenuBarContents(layout: layout, live: live, reports: reports)
    }

    // An agent row lands as its notification does, once the reopened pane reattaches to the agent's terminal.
    private func choose(_ target: MenuBarTarget) {
        guard case .agent(let address) = target else { return reopenWindows { [weak self] in self?.reveal(target) } }
        activate(.terminal(address))
    }

    private func reveal(_ target: MenuBarTarget) {
        switch target {
        case .layout: (keyController() ?? windows.first).map(Self.bringForward)
        case .settings: keyController()?.handle(.openSettings)
        case .workspace(let token):
            guard let (wc, place) = window(holdingPane: token), let id = wc.workspaceID(of: place.tab) else { return }
            wc.activateWorkspace(id)
            Self.bringForward(wc)
        case .agent: return
        }
    }

    private func window(holdingPane token: Int) -> (WindowController, (tab: TabID, pane: PaneHandle))? {
        windows.lazy.compactMap { wc in wc.pane(token: token).map { (wc, $0) } }.first
    }

    // A restore still retrying a failed load opens its windows only if they arrive within the budget.
    private func reopenWindows(then reopened: @escaping () -> Void = {}) {
        NSApp.activate(ignoringOtherApps: true)
        guard !isAwaitingLayout else { return }
        guard windows.isEmpty else { return reopened() }
        guard !isRestoringLayout else {
            openFreshLaunchWindow()
            return reopened()
        }
        guard let server = terminalServer, ownsServerTerminals, layoutRecorder == nil else {
            newWindow(initialCWD: nil, atLaunch: true)
            return reopened()
        }
        let written = lastWindowRecorder?.pendingWrite
        restoreLayout(
            load: {
                await written?.value
                return try await server.loadDocument(named: LayoutDocument.name).json
            },
            terminals: { try await server.relaunchTerminals() },
            removed: { await server.removedTerminals(among: $0) },
            budget: Self.layoutLoadBudget, then: reopened)
    }

    func applicationWillTerminate(_ notification: Notification) {
        keepAwake.turnOff()
        navSocket?.stop()
        controlSocket?.stop()
    }

    /// `windowWillClose` does not fire on termination, so quit has to tear each window down itself.
    private func tearDownAllWindows(then completion: @escaping () -> Void) {
        isQuitting = true
        let written = finishLayout()
        terminalServer?.detachAll()
        for wc in windows { wc.tearDownForQuit() }
        drainSessionSweeps { written.notify(queue: .main, execute: completion) }
    }

    private func makeLayoutRecorder(_ server: TerminalServer, storedSchema: Int?) -> LayoutRecorder {
        LayoutRecorder(
            storedSchema: storedSchema,
            capture: { [weak self, weak server] in
                guard let self else { return LayoutDocument(workspaces: []) }
                self.layoutViews.remember(self.windows.map { $0.layoutView(address: { server?.address(of: $0) }) })
                return LayoutDocument(
                    workspaces: self.windows.flatMap { $0.layout(address: { server?.address(of: $0) }) },
                    core: server?.coreID)
            },
            save: { [weak self, weak server] json in
                guard let self, let server else { return }
                try await self.saveLayout(json, to: server)
            })
    }

    // The last writer wins: a write another writer got ahead of rereads the version and goes again, once.
    private func saveLayout(_ json: Data, to server: TerminalServer) async throws {
        for attempt in 1...2 {
            let version: UInt64
            if let layoutVersion {
                version = layoutVersion
            } else {
                version = try await server.loadDocument(named: LayoutDocument.name).version
            }
            do {
                layoutVersion = try await server.saveDocument(named: LayoutDocument.name, json: json, version: version)
                return
            } catch let conflict as DocumentConflict {
                layoutVersion = nil
                if attempt == 2 { throw conflict }
            }
        }
    }

    // The teardown empties every window, so the last capture has to come before it.
    private func finishLayout() -> DispatchGroup {
        let written = DispatchGroup()
        guard let layoutRecorder = layoutRecorder ?? lastWindowRecorder else { return written }
        written.enter()
        layoutRecorder.finish(within: Self.quitLayoutBudget) { written.leave() }
        return written
    }

    private func drainSessionSweeps(then completion: @escaping () -> Void) {
        ShellSessionReaper.shared.drainForQuit(
            timeout: ShellSessionReaper.quitSweepBudget, completion: completion)
    }

    @objc func quitAndEndPrograms(_ sender: Any?) {
        guard let key = controlTarget() else {
            asksToEndProgramsOnOpen = true
            return reopenWindows()
        }
        key.window.makeKeyAndOrderFront(nil)
        key.presentConfirm(CloseWarning.quitEndingPrograms, scope: .window) { [weak self] in
            self?.endsProgramsAtQuit = true
            NSApp.terminate(nil)
        }
    }

    // A served program outlives the teardown's detach, so each one is ended through the server before the reply.
    private func quitEndingPrograms(keptBy server: TerminalServer?) -> NSApplication.TerminateReply {
        tearDownAllWindows {
            Task {
                await server?.endEveryTerminal(within: Self.endProgramsBudget)
                self.worktreeRemovals.whenIdle { self.replyToQuit(mayEndSession: server == nil) }
            }
        }
        return .terminateLater
    }

    // zen-server gives a killed program 6 seconds to end.
    private static let endProgramsBudget: TimeInterval = 10

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let kept = WorktreeServerSessions.serverKeptByQuit(
            terminalServer, build: ServerIdentity.build, bundleURL: Bundle.main.bundleURL,
            session: ServerIdentity.session(flavor: SocketFlavor.current),
            isOnlyInstance: flavorInstances?.isOnlyInstance ?? false)
        if endsProgramsAtQuit { return quitEndingPrograms(keptBy: kept) }
        guard let key = controlTarget() else {
            let written = finishLayout()
            worktreeRemovals.whenIdle {
                self.drainSessionSweeps {
                    written.notify(queue: .main) { self.replyToQuit(mayEndSession: kept == nil) }
                }
            }
            return .terminateLater
        }
        guard windows.contains(where: { $0.quitWouldStopWork(outside: kept) }) else {
            tearDownAllWindows {
                self.worktreeRemovals.whenIdle { self.replyToQuit(mayEndSession: kept == nil) }
            }
            return .terminateLater
        }
        if quitConfirmPending { return .terminateCancel }
        quitConfirmPending = true
        let tabCount = windows.reduce(0) { $0 + $1.tabCount }
        let prompt =
            kept == nil
            ? CloseWarning.quit(
                tabCount: tabCount, windowCount: windows.count, naming: windows.count == 1 ? quitNames(in: key) : [])
            : CloseWarning.quitKeepingServerPanes
        key.window.makeKeyAndOrderFront(nil)
        key.presentConfirm(
            prompt, scope: .window,
            onConfirm: { [weak self] in
                guard let self else {
                    NSApp.reply(toApplicationShouldTerminate: true)
                    return
                }
                self.quitConfirmPending = false
                self.tearDownAllWindows {
                    self.worktreeRemovals.whenIdle { self.replyToQuit(mayEndSession: kept == nil) }
                }
            },
            onCancel: { [weak self] in
                self?.quitConfirmPending = false
                NSApp.reply(toApplicationShouldTerminate: false)
            })
        return .terminateLater
    }

    // A session quit did not ask about stays running, even if its worktree went while quit waited.
    private func replyToQuit(mayEndSession: Bool) {
        guard mayEndSession, let terminalServer else { return NSApp.reply(toApplicationShouldTerminate: true) }
        Task {
            await WorktreeServerSessions.endIfWorktreeGone(
                terminalServer, build: ServerIdentity.build, bundleURL: Bundle.main.bundleURL,
                session: ServerIdentity.session(flavor: SocketFlavor.current),
                environment: WorktreeServerSessions.environment)
            NSApp.reply(toApplicationShouldTerminate: true)
        }
    }

    private func quitNames(in window: WindowController) -> [String] {
        let running = window.runningNamesInWindow()
        return running + window.connectedHostNames.filter { !running.contains($0) }
    }

    #if DEBUG
        func addWindowForTesting(atLaunch: Bool = false) { newWindow(initialCWD: nil, atLaunch: atLaunch) }

        func restoreLayoutForTesting(
            load: @escaping () async throws -> Data?, live: @escaping () async throws -> [LiveTerminal] = { [] },
            budget: TimeInterval, retryDelays: [TimeInterval] = [], then restored: @escaping () -> Void = {}
        ) {
            restoreLayout(
                load: load, terminals: { RelaunchTerminals(live: try await live()) }, removed: { _ in [] },
                budget: budget, retryDelays: retryDelays, then: restored)
        }

        var isRecordingLayoutForTesting: Bool { layoutRecorder != nil }

        var isPlacingAppearedTerminalsForTesting: Bool { isListingTerminals || listsTerminalsAgain }

        func routeForTesting(_ chord: KeyInterceptor.ReservedChord) { route(chord, in: keyController()) }

        func wireKeysForTesting(to target: any KeyTarget) -> KeyInterceptor {
            keyTargetForTesting = target
            wireKeys()
            return keys
        }

        func openLaunchWindowsForTesting(ownsServerTerminals owns: Bool = true) {
            ownsServerTerminals = owns
            openLaunchWindows()
        }

        var windowsForTesting: [WindowController] { windows }

        func setFlavorInstancesForTesting(_ instances: FlavorInstances?) { flavorInstances = instances }

        func controlResponderForTesting() -> ControlResponder { makeControlResponder() }

        func quitTeardownForTesting(then completion: @escaping () -> Void) {
            tearDownAllWindows(then: completion)
        }
    #endif
}
