import AppKit
import AppLog
import LayoutKit
import PageKit
import ServerKit
import TabKit
import TerminalKit
import WorktreeKit
import ZenTermCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private(set) var windows: [WindowController] = []
    private let worktreeRemovals = WorktreeRemovalTracker()
    private let machineLogins = MachineLogins()
    private let serverAgents = ServerAgents()
    private let windowlessAsks = WindowlessAsks(
        post: { AgentNotifier.shared.notify(.terminal($0.address), title: $0.title, body: $0.body) },
        clear: { AgentNotifier.shared.clear(.terminal($0)) })
    private let windowFrames: WindowFrameMemory
    private let layoutViews: LayoutViewMemory
    private let layoutCopies: LayoutCopies
    private let agentSetupOffer = AgentSetupOffer()
    private lazy var machineAdds = makeMachineAdds()
    private lazy var onboarding = OnboardingPresentation(
        offers: agentSetupOffer, machines: machineAdds, defaults: .standard,
        session: { [weak self] in self?.controlTarget() },
        workspaceSession: { [weak self] launch in self?.onboardingWorkspaceSession(launch: launch) },
        loadRemoteWorkspaces: { [weak self] done in
            let server = self?.terminalServer
            OnboardingWorkspaceSession.loadRemote(among: server?.machines ?? [], through: server, then: done)
        },
        onDismiss: { [weak self] in self?.onboardingClosed() })
    private lazy var retiredNotices = [
        notice(of: .sessionPersistence),
        notice(of: .cursorShader),
        RetiredSettingNotice(.remoteHosts) { [weak self] toast in
            guard let window = self?.controlTarget() else { return false }
            window.forms.offerAddMachine(toast)
            return true
        },
        movedShortcutsNotice,
    ]
    private lazy var movedShortcutsNotice: RetiredSettingNotice = RetiredSettingNotice(
        .movedShortcuts,
        canShow: { [weak self] in
            guard let self else { return false }
            return !isQuitting && !onboarding.isOpen
        },
        show: { [weak self] toast in
            guard let self, let window = controlTarget(), let config = movedShortcutsNotice.heldConfig else {
                return false
            }
            MovedShortcuts.offer(toast, for: config, in: window) { [weak self] in self?.movedShortcutsNotice.settle() }
            return true
        })
    private var controlResponder: ControlResponder?
    private let keys = KeyInterceptor(keepsLocal: { keepsOwnKeys($0.window ?? NSApp?.keyWindow) })
    private var navSocket: NavSocketServer?
    private var controlSocket: ControlServer?
    private var quitConfirmPending = false
    private var machineRedial: MachineRedial?
    private lazy var pageParentCheck = PageParentCheck(
        parents: { [weak self] in
            (self?.windows ?? []).reduce(into: []) { $0.formUnion($1.controlCoordinator.pageParents) }
        },
        ended: { [weak self] in await self?.terminalServer?.endedTerminals(among: $0) ?? [] },
        close: { [weak self] in self?.closePages(ofEnded: $0) })
    private var inFlightAdds: InFlightAdds?
    lazy var clipboardPaste = ClipboardPaste(
        remotePane: { [weak self] in self?.terminalServer?.remotePane(at: $0) },
        put: { [weak self] data, name, address in
            guard let server = await self?.terminalServer else { throw MachineCommand.NoServer(machine: address) }
            return try await server.put(data, named: name, beside: address)
        })
    lazy var remoteFileOpener = RemoteFileOpener(
        exec: { [weak self] argv, machine, timeout in
            guard let server = await self?.terminalServer else { throw MachineCommand.NoServer(machine: machine) }
            return try await server.exec(argv, in: nil, on: machine, timeout: timeout)
        },
        open: { NSWorkspace.shared.open($0) })

    var terminalServer: TerminalServer? {
        didSet {
            terminalServer?.onAddressesChanged = { [weak self] in
                self?.layoutSync?.layoutChanged()
                self?.landWindowlessFocus()
            }
            terminalServer?.onTerminalsAppeared = { [weak self] in self?.orphanPlacer.placeAppeared() }
            terminalServer?.onTerminalEnded = { [weak self] in self?.closePages(ofEnded: [$0]) }
            terminalServer?.onAwakeHoldsChanged = { [weak self] in
                guard let self, let server = self.terminalServer else { return }
                self.keepAwake.paneHoldsChanged(server.awakeHolds)
            }
            keepAwake.paneHoldsChanged(terminalServer?.awakeHolds ?? [])
            PageFolders.shared.serveFolder = { [weak terminalServer] folder in
                guard let terminalServer else { throw PageFolders.NoServer() }
                return try await terminalServer.serveFolder(folder.path, on: folder.machine)
            }
            PageFolders.shared.stopServing = { [weak terminalServer] folder in
                try await terminalServer?.stopServing(folder.path, on: folder.machine)
            }
            PageFolders.shared.watchFolder = { [weak terminalServer] folder, since, timeout in
                guard let terminalServer else { throw PageFolders.NoServer() }
                return try await terminalServer.watchFolder(
                    folder.path, on: folder.machine, since: since, timeout: timeout)
            }
            keepAwake.endPaneHolds = { [weak self, weak terminalServer] machine, done in
                guard let terminalServer else { return done(false) }
                Task {
                    do {
                        try await terminalServer.endAwakeHolds(on: machine)
                        done(true)
                    } catch {
                        Log.warning(
                            "keep awake: ending holds on \(machine ?? "this Mac") failed: \(error)", category: .app)
                        done(false)
                        self?.announce(KeepAwakeToasts.endFailed(machine: machine))
                    }
                }
            }
            terminalServer?.onProgramStatusesChanged = { [weak self] in
                guard let self, let server = self.terminalServer else { return }
                self.serverAgents.update(server.programStatuses)
                self.menuBar?.refresh()
            }
            terminalServer?.onMachinesChanged = { [weak self] in
                if let server = self?.terminalServer { SidebarFolds.shared.machinesChanged(server.machines) }
                NotificationCenter.default.post(name: .machinesDidChange, object: nil)
                guard let self, let server = self.terminalServer else { return }
                MachineNames.remember(server.machines)
                self.layoutCopies.reconcile(
                    names: Dictionary(server.machines.map { ($0.id, $0.name) }) { first, _ in first })
                self.layoutSync?.machinesChanged(server.machines)
                self.machinesChanged()
                self.pageParentCheck.run()
            }
            terminalServer?.onDocumentChanged = { [weak self] in self?.layoutSync?.documentChanged($0) }
            terminalServer?.onDocumentsMissed = { [weak self] in
                self?.layoutSync?.documentsMissed()
                self?.pageParentCheck.run()
            }
            MachineCommand.useRemoteTransport(terminalServer.map(MachineCommand.remoteTransport(through:)))
            PageForwards.use(terminalServer)
            machineRedial = terminalServer.map(MachineRedial.init(server:))
            inFlightAdds = terminalServer.map(InFlightAdds.init(server:))
        }
    }
    private var flavorInstances: FlavorInstances?
    private lazy var orphanPlacer = OrphanPlacer(
        server: { [weak self] in self?.terminalServer }, adopters: { [weak self] in self?.adoptingWindows() ?? [] },
        isOnlyInstance: { [weak self] in self?.flavorInstances?.isOnlyInstance ?? true },
        mayPlaceAppeared: { [weak self] in self?.placesAppearedTerminals ?? false },
        settling: { [weak self] in self?.layoutSync?.settling(of: $0) ?? .unknown })
    // Made once the launch has restored the last layout, so its first write never replaces one not yet read.
    private var layoutSync: LayoutSync?
    // The quit write never holds the quit longer than this.
    private static let quitLayoutBudget: TimeInterval = 1
    // A closed tool float's run or kill still in flight at quit gets this long to reach its server.
    private static let quitEndsBudget: TimeInterval = 1.5
    // Past this the launch opens a fresh window, which a later layout replaces unless it was used.
    static let layoutLoadSeconds: TimeInterval = 2
    let layoutLoadBudget = LayoutLoadBudget()
    // A load that failed is tried again on this schedule, its last delay repeating, and the layout is not recorded
    // until one answers, so a server that is slow to come up never has its saved layout overwritten.
    nonisolated static let layoutLoadRetryDelays: [TimeInterval] = [1, 2, 5, 10, 30]
    private weak var freshLaunchWindow: WindowController?
    private var freshLaunchFrame = LaunchWindowFrame(.zero)
    private var pendingTourFrame: NSRect?
    private var isQuitting = false
    private var endsProgramsAtQuit = false
    // Quit and End Programs confirms in a window, so with none open it asks in the first one that opens.
    private var endProgramsAskOnOpen: QuitOrigin?
    // Set by a Quit item's action and read by the quit it starts, so a quit from anywhere else is code's. A person's
    // Cmd-Q while a quit's confirm is up makes that quit theirs.
    private var quitAsker: QuitOrigin?
    private var quitOrigin = QuitOrigin.code
    private let launchingPane = LaunchingPane(environment: ProcessInfo.processInfo.environment)
    private var isRestoringLayout = false
    // A menu bar choice waits for the first window a reopen shows: the restored layout, or the fresh one a failed load opens.
    private var pendingReveal: (() -> Void)?
    // Finished on the last window's close: quit and a reopen wait for its write.
    private var lastWindowSync: LayoutSync?
    private var menuBar: MenuBarPresence?
    // The last window's workspaces as it closed, which name the menu bar's rows while no window is open.
    private var windowlessLayout: [LayoutDocument.Workspace] = []
    private var menuBarAgentAges = MenuBarAgentAges()
    private var updateController: UpdateController?
    #if DEBUG
        private var updateSimulator: UpdateSimulator?
        private weak var keyTargetForTesting: (any KeyTarget)?
    #endif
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
                guard let self, let target = self.controlTarget() else { return false }
                for window in self.windows { window.forms.dismissConfigDiagnosticsToast() }
                target.forms.showConfigDiagnosticsToast(content, landingScope: scope)
                return true
            },
            retractDiagnostics: { [weak self] in
                for window in self?.windows ?? [] { window.forms.dismissConfigDiagnosticsToast() }
            },
            announceConflicts: { [weak self] conflicts in
                guard let self, let target = self.controlTarget() else { return false }
                for window in self.windows where window !== target { window.forms.dismissConflictToasts() }
                target.forms.showConflictToasts(conflicts)
                return true
            },
            retractConflicts: { [weak self] in
                for window in self?.windows ?? [] { window.forms.dismissConflictToasts() }
            },
            applyAutoCheckSetting: { [weak self] in self?.updateController?.applyAutoCheckSetting() },
            applyMenuBarSetting: { [weak self] in self?.menuBar?.showsWithWindows = $0 },
            publishTheme: { ThemePublisher.publish() }))

    init(
        windowFrames: WindowFrameMemory = WindowFrameMemory(), layoutViews: LayoutViewMemory = LayoutViewMemory(),
        layoutCopies: LayoutCopies = LayoutCopies()
    ) {
        self.windowFrames = windowFrames
        self.layoutViews = layoutViews
        self.layoutCopies = layoutCopies
        super.init()
        AgentNotifier.shared.onActivate = { [weak self] target in self?.activate(target) }
    }

    /// The menu goes up before the config load, which reads `NSApp.mainMenu` for the chords it protects.
    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.fileSink = .standard(flavor: SocketFlavor.current)
        PageUserAgent.prepare()

        worktreeRemovals.onChanged = { [weak self] change in
            if case .removed(let path, _) = change { GitRepoStatus.forgetWorktree(at: path, on: .thisMac) }
            for window in self?.windows ?? [] { window.forms.worktreeRemovalsChanged(change) }
        }

        UserDefaults.standard.register(defaults: ["ApplePressAndHoldEnabled": false])

        if windowFrames.frame == nil { movedShortcutsNotice.settle() }

        MainMenu.install(onboarding: onboarding)

        TerminalFont.registerBundled()
        AppConfig.loadAtLaunch()
        applyThemeAppearance()
        terminalServer = ServerIdentity.current()
        flavorInstances = FlavorInstances.forCurrentFlavor()
        MotionConfig.apply(GeneralConfig.current.reduceMotion)
        ConfigLoader.loadWorkspaces { GitRepoStatus.refreshWorktrees($0.map(\.path), on: .thisMac) { _, _ in } }
        WorktreeServerSessions.sweepAtLaunch(recording: ServerIdentity.session(flavor: SocketFlavor.current))

        if GeneralConfig.current.debug { Log.isVerbose = true }
        Log.info("ZenTerm launched v\(AppVersion.current) (core \(coreVersion()))", category: .app)

        keepAwake.onRelease = { [weak self] release in
            guard let self else { return }
            let panes = self.keepAwake.paneHolds.here
            self.announce(KeepAwakeToasts.ended(release, panesHolding: panes))
        }
        // swiftlint:disable:next discarded_notification_center_observer - lives as long as the app
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.keepAwake.didWake() }
        }
        // swiftlint:disable:next discarded_notification_center_observer - lives as long as the app
        NotificationCenter.default.addObserver(
            forName: SavedMachineOrder.didChange, object: UserDefaults.standard, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                NotificationCenter.default.post(name: .machinesDidChange, object: nil)
                self?.machinesChanged()
            }
        }

        if UpdateController.isSupported {
            updateController = UpdateController(announce: { [weak self] in self?.announce($0) })
        }
        #if DEBUG
            if updateController == nil {
                updateSimulator = UpdateSimulator(announce: { [weak self] in self?.announce($0) })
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

        let control = startControlSocket()
        NavRegistry.shared.recordsIssuedTokens = socket.holdsFlavorPath || control.holdsFlavorPath
        ownsServerTerminals = socket.holdsFlavorPath || control.holdsFlavorPath
        PageImageStore.shared = control.holdsFlavorPath ? .persistent : PageImageStore(folder: nil)
        if control.holdsFlavorPath { PageHistory.shared = .persistent }
        if control.holdsFlavorPath { registerControlSocket() }

        menuBar = MenuBarPresence(
            showsWithWindows: GeneralConfig.current.menuBarWithWindows,
            load: { [weak self] in await self?.menuBarContents() },
            choose: { [weak self] target in self?.choose(target) })
        onboarding.launch(frame: windowFrames.frame) { [weak self] frame, target in
            guard let self else { return }
            if layoutLoadBudget.isAwaiting {
                pendingTourFrame = frame
            } else if let target {
                handoffTourFrame(frame, to: target)
            }
        }
        openLaunchWindows()
        configApplier.surfaceConfigNotices()
        let config = ConfigFolder.generalConfig(in: ConfigLoader.defaultRoot)
        for notice in retiredNotices { notice.readConfig(at: config) }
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

        NotificationCenter.default.addObserver(
            self, selector: #selector(windowIsFree), name: NSWindow.didBecomeKeyNotification, object: nil)

        // swiftlint:disable:next discarded_notification_center_observer - lives as long as the app
        NotificationCenter.default.addObserver(
            forName: .configDidChange, object: nil, queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self else { return }
                let change = ConfigChange.from(note)
                self.configApplier.apply(change)
                if change.contains(.theme) { self.applyThemeAppearance() }
                if change.contains(.keepAwake), let refusal = self.keepAwake.settingsChanged() {
                    self.announce(KeepAwakeToasts.refused(refusal))
                }
            }
        }

        updateController?.start()

        NSApp.activate(ignoringOtherApps: true)
    }

    // Unset, the window blur, menus and pages follow the Mac, and a dark Mac greys a light theme.
    private func applyThemeAppearance() {
        let appearance = themeAppearance(background: Theme.current.chrome.background.hex())
        NSApp.appearance = appearance == .light ? NSAppearance(named: .aqua) : nil
    }

    private func notice(of setting: RetiredSettingNotice.Setting) -> RetiredSettingNotice {
        RetiredSettingNotice(
            setting,
            canShow: { [weak self] in
                guard let self else { return false }
                return !isQuitting && !onboarding.isOpen
            },
            show: { [weak self] toast in
                guard let window = self?.controlTarget() else { return false }
                window.showToast(toast)
                return true
            })
    }

    private func wireKeys() {
        keys.onKeyAction = { [weak self] chord in self?.route(chord, in: self?.keyTarget()) }
        keys.onKeyToFocus = { [weak self] event in
            let target = self?.keyTarget()
            let pasted = self?.clipboardPaste.controlV(event, at: NSApp.keyWindow?.firstResponder) { [weak target] in
                target?.showToast($0)
            }
            guard pasted == nil else { return true }
            target?.keyReachedFocus(event)
            return false
        }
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
        keys.setKeymap(LoadedConfig.current.keymap)
    }

    private func route(_ chord: KeyAction, in target: (any KeyTarget)?) {
        target?.markUsed()
        if windows.isEmpty, [.command(.newWindow), .command(.newWorkspace)].contains(chord) { return reopenWindows() }
        if case .command(.newWindow) = chord {
            if let target, target.isModalOverlayOpen || target.isConfirmOpen { return }
            newWindow(
                initialCWD: ShellLaunch.newSessionCWD(focused: target?.sessionCWD),
                atLaunch: false)
            return
        }
        if case .command(.reloadConfig) = chord {
            AppConfig.reload(force: true)
            return
        }
        if case .command(.checkForUpdates) = chord {
            guard let updateController else {
                announce(UpdateController.inertNotice)
                return
            }
            updateController.checkForUpdates()
            return
        }
        if case .command(.clearPageHistory) = chord {
            let history = PageHistory.shared
            history.clear()
            Task {
                await history.finishSaving()
                announce(PageHistory.clearedToast(stored: history.isStored))
            }
            return
        }
        if case .command(.keepAwake) = chord, keepAwake.hold != nil { return }
        if let start = Self.keepAwakeStart(for: chord) {
            if let refusal = keepAwake.start(start.until, keepsDisplayOn: start.display) {
                announce(KeepAwakeToasts.refused(refusal))
            }
            return
        }
        if case .command(.keepAwakeOff) = chord {
            keepAwake.turnOff()
            return
        }
        switch chord {
        case .command(.increaseFontSize), .command(.decreaseFontSize), .command(.resetFontSize):
            if let target, target.isModalOverlayOpen || target.isConfirmOpen { return }
            switch chord {
            case .command(.increaseFontSize): applyFontSize(showingOn: target) { SessionFontSize.step(by: 1) }
            case .command(.decreaseFontSize): applyFontSize(showingOn: target) { SessionFontSize.step(by: -1) }
            default: applyFontSize(showingOn: target) { SessionFontSize.reset() }
            }
        default: target?.handle(chord)
        }
    }

    static func keepAwakeStart(
        for chord: KeyAction
    ) -> (until: KeepAwake.Until?, display: Bool?)? {
        switch chord {
        case .command(.keepAwake): return (.turnedOff, nil)
        case .command(.keepAwakeUntilAgentsFinish): return (.agentsFinish, nil)
        case .command(.keepAwakeForOneHour): return (.duration(60 * 60), nil)
        case .command(.keepAwakeDisplay): return (nil, true)
        default: return nil
        }
    }

    private func activeAgentCount() -> Int {
        windows.reduce(into: Set<SurfaceID>()) { $0.formUnion($1.workingAgents) }.count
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
            pushes: noticeReachesDesktop(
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

    // A file panel has shortcuts of its own, such as the one that shows hidden files.
    private static func keepsOwnKeys(_ window: NSWindow?) -> Bool { window is ShowcaseWindow || window is NSSavePanel }

    private func keyTarget() -> (any KeyTarget)? {
        #if DEBUG
            if let keyTargetForTesting { return keyTargetForTesting }
        #endif
        return keyController()
    }

    private func keyController() -> WindowController? {
        guard let key = NSApp.keyWindow else {
            return Self.frontmost(of: windows, in: NSApp.orderedWindows, window: \.window)
        }
        return windows.first { $0.window === key }
    }

    // The key window first, so a terminal zen placed before its own request reached the app opens where zen's would.
    private func adoptingWindows() -> [WindowController] {
        let key = controlTarget()
        return windows.filter { $0 === key } + windows.filter { $0 !== key }
    }

    private func controlTarget() -> WindowController? {
        Self.controlTarget(of: windows, key: NSApp.keyWindow, in: NSApp.orderedWindows, window: \.window)
    }

    static func controlTarget<Controller, Window: AnyObject>(
        of controllers: [Controller], key: Window?, in ordered: [Window], window: (Controller) -> Window
    ) -> Controller? {
        controllers.first { window($0) === key } ?? frontmost(of: controllers, in: ordered, window: window)
    }

    private func announce(_ toast: ToastContent) {
        Self.announce(toast, among: windows, key: NSApp.keyWindow, in: NSApp.orderedWindows, window: \.window) {
            $0.showToast($1)
        }
    }

    // An app toast lands where a control command does, so a key window that is not a terminal does not drop it.
    static func announce<Controller, Window: AnyObject>(
        _ toast: ToastContent, among controllers: [Controller], key: Window?, in ordered: [Window],
        window: (Controller) -> Window, show: (Controller, ToastContent) -> Void
    ) {
        guard let target = controlTarget(of: controllers, key: key, in: ordered, window: window) else { return }
        show(target, toast)
    }

    static func frontmost<Controller, Window: AnyObject>(
        of controllers: [Controller], in ordered: [Window], window: (Controller) -> Window
    ) -> Controller? {
        ordered.compactMap { shown in controllers.first { window($0) === shown } }.first ?? controllers.first
    }

    func startControlSocket(placement: SocketListener.Placement = .standard) -> ControlServer {
        let responder = makeControlResponder()
        controlResponder = responder
        let control = ControlServer(placement: placement) { responder.respond(to: $0, hangup: $1, reply: $2) }
        control.start()
        controlSocket = control
        return control
    }

    private func makeControlResponder() -> ControlResponder {
        ControlResponder(
            windows: { [weak self] in self?.windows ?? [] }, keyWindow: { [weak self] in self?.controlTarget() },
            bringForward: { Self.bringForward($0) },
            isInFront: { NSApp.isActive && $0.window.isKeyWindow }, worktreeRemovals: worktreeRemovals,
            runAction: { [weak self] in self?.route($0, in: self?.controlTarget()) },
            machineLogins: machineLogins, terminalAddress: { [weak self] in self?.terminalServer?.address(of: $0) },
            placeTerminal: { [weak self] address, done in
                guard let self else { return done() }
                self.orphanPlacer.place(address, then: done)
            })
    }

    private func reportBackendShadow() {
        guard let surface = windows.lazy.compactMap({ $0.anyTerminalSurface }).first else { return }
        BackendShadow.report(assembled: LoadedConfig.current.keymap, probe: { surface.disposition(of: $0) })
    }

    // A second instance of the flavor shares its server session, and the first one shows those terminals and
    // owns the layout document.
    private var ownsServerTerminals = true

    private func onboardingWorkspaceSession(launch: Bool) -> OnboardingWorkspaceSession {
        let target = controlTarget() ?? windows.first
        let fallback = freshLaunchWindow.flatMap { window -> WindowController? in
            !window.didTearDown && window.isUntouched ? window : nil
        }
        let untouched = fallback.flatMap { window in
            launch && window.window.frame == freshLaunchFrame.untouchedFrame ? window : nil
        }
        return OnboardingWorkspaceSession(
            windows: windows, target: target,
            untouchedHome: untouched.map { WorkspacePlace(window: $0, id: $0.activeWorkspaceID) },
            isRestoring: isRestoringLayout, fallbackHome: fallback)
    }

    private func onboardingClosed() {
        guard !isQuitting else { return }
        guard let target = controlTarget() else {
            if !layoutLoadBudget.isAwaiting { menuBar?.windowsChanged(anyOpen: false) }
            return
        }
        resumeSetupOffers(in: target)
        for notice in retiredNotices { notice.windowOpened() }
    }

    private func resumeSetupOffers(in target: WindowController) {
        agentSetupOffer.resume { target.attentionCoordinator.agentSetupToasts.showStartup($1, for: $0) }
    }

    private func openLaunchWindows() {
        guard let server = terminalServer, ownsServerTerminals else {
            openFreshLaunchWindow()
            for notice in retiredNotices { notice.launchWindowsOpened() }
            reportBackendShadow()
            return
        }
        restoreLayout(
            load: { try await server.loadDocument(named: LayoutDocument.name) },
            terminals: { try await server.relaunchTerminals() },
            removed: { await server.removedTerminals(among: $0) },
            ended: { await server.endedTerminals(among: $0) },
            budget: Self.layoutLoadSeconds)
    }

    enum LayoutLoad {
        case failed
        case loaded(LayoutRestore, restored: [String?: LayoutSync.Restored])
    }

    private func restoreLayout(
        load: @escaping () async throws -> StoredDocument?, terminals: @escaping () async throws -> RelaunchTerminals,
        removed: @escaping @Sendable (Set<String>) async -> Set<String>,
        ended: @escaping @Sendable (Set<String>) async -> Set<String>,
        budget: TimeInterval, retryDelays: [TimeInterval] = AppDelegate.layoutLoadRetryDelays,
        then restored: @escaping () -> Void = {}
    ) {
        let started = Date()
        pendingReveal = restored
        isRestoringLayout = true
        layoutLoadBudget.start(budget) { [weak self] in
            guard let self, !self.isQuitting else { return }
            Log.info("layout document still loading after \(budget) s, opening a fresh window", category: .workspace)
            self.openFreshLaunchWindow()
            self.revealOnce()
            self.launchWindowsOpened()
        }
        let views = layoutViews.saved
        let copies = layoutCopies
        Task { [weak self] in
            var attempt = 0
            var restored: [String?: LayoutSync.Restored] = [:]
            while true {
                let outcome = await Self.layoutRestore(
                    load: load, terminals: terminals, removed: removed, ended: ended, views: views, copies: copies)
                let elapsed = Int(Date().timeIntervalSince(started) * 1000)
                Log.info("layout document load took \(elapsed) ms", category: .workspace)
                guard let self, !self.isQuitting else { return }
                let inTime = self.layoutLoadBudget.answer()
                if case .loaded(_, let read) = outcome { restored = read }
                for case (let id?, let machine) in restored {
                    machine.machineName.map { MachineNames.remember($0, for: id) }
                }
                if case .loaded(let restore, _) = outcome, !restore.windows.isEmpty {
                    for window in restore.windows {
                        self.newWindow(initialCWD: nil, atLaunch: inTime, restoring: window)
                    }
                } else if inTime {
                    self.openFreshLaunchWindow()
                    self.revealOnce()
                }
                if case .loaded(let restore, _) = outcome {
                    self.orphanPlacer.place(restore)
                    if !restore.windows.isEmpty { self.closeFreshLaunchWindowIfUntouched() }
                }
                if inTime { self.launchWindowsOpened() }
                if case .loaded = outcome { self.revealOnce() }
                guard case .failed = outcome, !retryDelays.isEmpty else { break }
                let delay = retryDelays[min(attempt, retryDelays.count - 1)]
                attempt += 1
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            self?.startRecordingLayout(restored: restored)
            self?.endProgramsAskOnOpen = nil
        }
    }

    private func revealOnce() {
        let reveal = pendingReveal
        pendingReveal = nil
        reveal?()
    }

    // The launch's own announcement finds no window to show in, since these open after the load.
    private func launchWindowsOpened() {
        if let frame = pendingTourFrame, let target = windows.last {
            handoffTourFrame(frame, to: target.window)
        }
        pendingTourFrame = nil
        configApplier.surfaceConfigNotices()
        for notice in retiredNotices { notice.launchWindowsOpened() }
        reportBackendShadow()
    }

    private func handoffTourFrame(_ frame: NSRect, to target: NSWindow) {
        guard let controller = windows.first(where: { $0.window === target }),
            target.isVisible, !target.isMiniaturized, !target.styleMask.contains(.fullScreen),
            controller.layoutFrame == target.frame
        else { return }
        let previous = target.frame
        if controller === freshLaunchWindow, previous != freshLaunchFrame.untouchedFrame { return }
        controller.window.setFrameWithinLimits(frame, animate: false)
        if controller === freshLaunchWindow {
            freshLaunchFrame.inherit(frame, from: previous, applied: target.frame)
        }
        windowFrames.remember(target, placedFrame: target.frame)
        controller.onLayoutChanged?()
    }

    private func openFreshLaunchWindow() {
        newWindow(initialCWD: nil, atLaunch: true)
        freshLaunchWindow = windows.last
        freshLaunchFrame = LaunchWindowFrame(windows.last?.window.frame ?? .zero)
        onboarding.workspacesDidChange()
    }

    // Runs after the orphans are placed, so a fresh window that took one stays.
    private func closeFreshLaunchWindowIfUntouched() {
        guard let fresh = freshLaunchWindow, windows.contains(where: { $0 === fresh }), fresh.isUntouched,
            fresh.window.frame == freshLaunchFrame.untouchedFrame
        else { return }
        if let frame = freshLaunchFrame.replacementFrame, let replacement = windows.last, replacement !== fresh {
            handoffTourFrame(frame, to: replacement.window)
        }
        Log.info("closing the untouched fresh window the late layout replaces", category: .workspace)
        fresh.window.close()
        configApplier.resurfaceConfigNotices()
        for notice in retiredNotices { notice.windowHoldingItClosed() }
    }

    static func layoutRestore(
        load: @escaping () async throws -> StoredDocument?, terminals: @escaping () async throws -> RelaunchTerminals,
        removed: @escaping @Sendable (Set<String>) async -> Set<String>,
        ended: @escaping @Sendable (Set<String>) async -> Set<String>, views: LayoutViewMemory.Saved,
        copies: LayoutCopies
    ) async -> LayoutLoad {
        let data: StoredDocument?
        let listed: RelaunchTerminals
        do {
            async let loaded = load()
            async let listing = terminals()
            (data, listed) = try await (loaded, listing)
        } catch {
            Log.warning("layout document not loaded, trying again: \(error)", category: .workspace)
            return .failed
        }
        let (restore, restored) = await restore(
            from: data, copies: copies.all, listed: listed, removed: removed, ended: ended, views: views,
            configRoot: ConfigLoader.defaultRoot)
        return .loaded(restore, restored: restored)
    }

    @concurrent
    private static func restore(
        from data: StoredDocument?, copies: [LayoutCopies.Copy], listed: RelaunchTerminals,
        removed: @escaping @Sendable (Set<String>) async -> Set<String>,
        ended: @escaping @Sendable (Set<String>) async -> Set<String>, views: LayoutViewMemory.Saved, configRoot: URL
    ) async -> (LayoutRestore, [String?: LayoutSync.Restored]) {
        let launch = LayoutSync.launch(local: data, copies: copies, machines: listed.machines, core: listed.core)
        async let gone = removed(LayoutRestore.addressesMissing(from: listed, in: launch.local))
        async let endedParents = ended(
            LayoutRestore.pageParentsMissing(
                from: listed, in: launch.local.workspaces + launch.elsewhere.flatMap(\.workspaces)))
        let restore = await LayoutRestore.resolved(
            document: launch.local, elsewhere: launch.elsewhere, live: listed.live, liveElsewhere: listed.elsewhere,
            endedForGood: listed.endedForGood,
            removed: gone, endedParents: endedParents, core: listed.core, views: views.windows(in: launch.local),
            configRoot: configRoot)
        return (restore, launch.restored)
    }

    private var placesAppearedTerminals: Bool {
        ownsServerTerminals && layoutSync != nil && !isQuitting
    }

    private func machinesChanged() {
        for window in windows { window.machinesChanged() }
        onboarding.refreshWorkspaceEntries()
        machineAdds.machinesChanged()
    }

    private func closePages(ofEnded parents: Set<String>) {
        for window in windows { window.controlCoordinator.closePages(ofEnded: parents) }
    }

    private func startRecordingLayout(restored: [String?: LayoutSync.Restored]) {
        isRestoringLayout = false
        guard let terminalServer, layoutSync == nil else { return }
        lastWindowSync = nil
        let sync = makeLayoutSync(terminalServer, restored: restored)
        layoutSync = sync
        sync.onNewerLayoutsChanged = { [weak self] in self?.machinesChanged() }
        sync.onShown = { [weak self] in
            self?.orphanPlacer.placeAppeared()
            self?.pageParentCheck.run()
        }
        if !sync.newerLayouts.isEmpty { machinesChanged() }
        if terminalServer.hasListedMachines { sync.machinesChanged(terminalServer.machines) }
        sync.layoutChanged()
        pageParentCheck.run()
        orphanPlacer.placeAppeared()
        onboarding.workspacesDidChange()
    }

    private func machineActions() -> MachineFormOverlay.Actions? {
        guard let server = terminalServer else { return nil }
        return MachineFormOverlay.Actions(
            change: { [weak server] change, name in try await server?.change(change, machine: name) },
            reconnect: { [weak self] name, ended in
                guard let redial = self?.machineRedial else { return ended(MachineSetup.ServerGone()) }
                redial.reconnect(name, ended: ended)
            },
            bundledBuild: { [weak server] in await server?.bundledBuild() },
            setup: { [weak server, weak inFlightAdds, machineLogins] job in
                MachineSetup(
                    job: job,
                    runner: MachineSetup.Runner(
                        add: { add, askpass, deadline in
                            guard let server else { throw MachineSetup.ServerGone() }
                            let added = try await server.add(add, askpass: askpass, deadline: deadline)
                            MachineAppearance.remember(add, added: added)
                            return added
                        },
                        change: { change, name, deadline in
                            guard let server else { throw MachineSetup.ServerGone() }
                            try await server.change(change, machine: name, deadline: deadline)
                        },
                        claim: { target in inFlightAdds.map { $0.claim(target) } ?? .untracked }),
                    logins: machineLogins)
            })
    }

    private func makeMachineAdds() -> MachineAdds {
        let configRoot = ConfigLoader.defaultRoot
        return MachineAdds(
            access: MachineAdds.Access(
                machines: { [weak self] in
                    guard let server = self?.terminalServer, server.hasListedMachines else { return nil }
                    return SavedMachineOrder().arranged(server.machines)
                },
                makeSetup: { [weak self] in self?.machineActions()?.setup },
                hosts: { await MachineTargets.load(added: [], configRoot: configRoot) }),
            session: MachineAdds.Session { [weak self] in self?.controlTarget() })
    }

    // On the next turn, since the window is still putting its own focus in place.
    @objc private func windowIsFree() {
        DispatchQueue.main.async { [weak self] in self?.machineAdds.windowIsFree() }
    }

    private func newWindow(initialCWD: URL?, atLaunch: Bool, restoring: LayoutRestore.Window? = nil) {
        let offset = CGFloat(windows.count) * 28
        let rect = NSRect(x: 0, y: 0, width: 900, height: 560).offsetBy(dx: offset, dy: -offset)
        let wc = WindowController(
            contentRect: rect, initialCWD: initialCWD, terminalServer: terminalServer,
            sidebarDocked: restoring?.sidebarDocked)
        if let scope = restoring?.machineScope { wc.sidebar.restoreScope(scope) }
        wc.sidebar.onScopeChosen = { [weak wc] in wc?.onLayoutChanged?() }
        wc.keybindCapturer = keys
        wc.keyModeHost = keys
        wc.onAppGlobalCommand = { [weak self] chord in self?.route(chord, in: self?.keyController()) }
        wc.worktreeRemovals = worktreeRemovals
        wc.keepAwake = keepAwake
        wc.clipboardPaste = clipboardPaste
        wc.window.fileDrop = FileDrop(window: wc)
        wc.window.onUncovered = { [weak self] in self?.windowIsFree() }
        wc.remoteFileOpener = remoteFileOpener
        wc.frameMemory = windowFrames
        wc.updateFlow = updateFlow
        wc.onWorkingAgentsChanged = { [weak self] in self?.keepAwake.activityChanged() }
        wc.agentSetupOffer = agentSetupOffer
        wc.onClosedByRemovalAtPath = { [weak self, weak wc] path in
            self?.windows.reduce(ClosedByRemoval()) {
                $0.adding($1.closedByRemoval(atPath: path), isThisWindow: $1 === wc)
            } ?? ClosedByRemoval()
        }
        wc.openWorkspacesElsewhere = { [weak self, weak wc] in
            self?.windows.filter { $0 !== wc }.flatMap { $0.runningWorkspaces() } ?? []
        }
        wc.onOpenWorkspacesChanged = { [weak self, weak wc] in
            for window in self?.windows.filter({ $0 !== wc }) ?? [] { window.forms.refreshOpenPicker() }
            self?.menuBar?.refresh()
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
            self?.layoutSync?.layoutChanged()
            self?.menuBar?.refresh()
            self?.onboarding.workspacesDidChange()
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
        wc.listMachines = { [weak self] in SavedMachineOrder().arranged(self?.terminalServer?.machines ?? []) }
        wc.newerLayoutMachines = { [weak self] in self?.layoutSync?.newerLayouts ?? [] }
        wc.machineActions = { [weak self] in self?.machineActions() }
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
        wc.onWillTearDown = { [weak self, weak wc] in
            guard let self, let wc else { return false }
            return self.keepWork(ofClosing: wc)
        }
        wc.onClosed = { [weak self, weak wc] in
            guard let self, let wc else { return }
            self.windows.removeAll { $0 === wc }
            self.onboarding.workspacesDidChange()
            self.layoutSync?.layoutChanged()
            self.keepAwake.activityChanged()
            if self.windows.isEmpty, !self.isQuitting {
                if !self.onboarding.isOpen { self.menuBar?.windowsChanged(anyOpen: false) }
                self.windowlessAsks.dropFocus()
            }
        }
        let endsWindowless = menuBar?.isWindowless == true
        windows.append(wc)
        menuBar?.windowsChanged(anyOpen: true)
        if !onboarding.isOpen { resumeSetupOffers(in: wc) }
        if let restoring { wc.restore(restoring.workspaces, active: restoring.activeWorkspace) }
        wc.mountAndStart()
        if restoring != nil {
            wc.window.setFrameWithinLimits(wc.window.frame, animate: false)
            wc.yieldSidebarIfNarrow(forPanes: true)
        }
        if (atLaunch || restoring != nil) && !endsWindowless {
            onboarding.orderLaunchWindow(wc.window)
        } else {
            wc.window.makeKeyAndOrderFront(nil)
        }
        onboarding.workspacesDidChange()
        if endsWindowless { configApplier.resurfaceConfigNotices() }
        for notice in retiredNotices { notice.windowOpened() }
        if let origin = endProgramsAskOnOpen {
            endProgramsAskOnOpen = nil
            DispatchQueue.main.async { self.askToEndPrograms(askedBy: origin) }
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

        // A `.build` binary has no bundle icon, so macOS shows a folder in the Dock.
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

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(reportAnIssue(_:)), #selector(exportDiagnostics(_:)):
            return keyController() != nil
        default: return true
        }
    }

    @objc func exportDiagnostics(_ sender: Any?) {
        keyController()?.exportDiagnostics()
    }

    @objc func clearPageHistory(_ sender: Any?) { route(.command(.clearPageHistory), in: keyTarget()) }

    @objc func reportAnIssue(_ sender: Any?) {
        keyController()?.forms.openReportIssue()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if onboarding.reopen(hasVisibleWindows: flag) { return false }
        guard windows.isEmpty else { return true }
        reopenWindows()
        return false
    }

    private func serverKeepingWork(closing wc: WindowController) -> TerminalServer? {
        guard
            LastWindowClose.keepsWork(
                closing: wc, open: windows, isQuitting: isQuitting, ownsServerTerminals: ownsServerTerminals,
                isRecordingLayout: layoutSync != nil)
        else { return nil }
        return WorktreeServerSessions.serverKeptByQuit(
            terminalServer, build: ServerIdentity.build, bundleURL: Bundle.main.bundleURL,
            session: ServerIdentity.session(flavor: SocketFlavor.current),
            isOnlyInstance: flavorInstances?.isOnlyInstance ?? false)
    }

    // The layout is captured while the window still holds its panes, and the panes detach before the teardown.
    private func keepWork(ofClosing wc: WindowController) -> Bool {
        guard let server = serverKeepingWork(closing: wc) else { return false }
        LastWindowNotice.shared.closed(
            keepingPrograms: wc.allTerminalSurfaces.contains { $0.isBusy && server.serves($0) })
        layoutSync?.finish(within: Self.quitLayoutBudget) {}
        lastWindowSync = layoutSync
        layoutSync = nil
        windowlessLayout = wc.layout(address: { server.address(of: $0) })
        menuBarAgentAges.lastWindowClosed(serverAgents.records)
        wc.endToolFloats()
        server.detach(wc.allTerminalSurfaces)
        return true
    }

    // Nil when the server cannot answer, so the menu keeps what it last showed.
    private func menuBarContents() async -> MenuBarContents? {
        guard let server = terminalServer, ownsServerTerminals else { return .nothingRunning }
        guard let live = try? await server.liveTerminals(onEveryMachine: true) else { return nil }
        let reports = menuBarAgentAges.reports(
            serverAgents.records, live: live, now: Date(), windowOpen: !windows.isEmpty)
        let layout =
            windows.isEmpty ? windowlessLayout : windows.flatMap { $0.layout(address: { server.address(of: $0) }) }
        return MenuBarContents(layout: layout, live: live, reports: reports, machines: server.machines)
    }

    // An agent row lands as its notification does, once the reopened pane reattaches to the agent's terminal.
    private func choose(_ target: MenuBarTarget) {
        guard case .agent(let address) = target else { return reopenWindows { [weak self] in self?.reveal(target) } }
        activate(.terminal(address))
    }

    private func reveal(_ target: MenuBarTarget) {
        switch target {
        case .layout: (keyController() ?? windows.first).map(Self.bringForward)
        case .settings:
            guard let target = controlTarget() else { return }
            Self.bringForward(target)
            if target.modal?.kind != .settings { target.handle(.command(.openSettings)) }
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
        guard !layoutLoadBudget.isAwaiting else { return }
        guard windows.isEmpty else { return reopened() }
        guard !isRestoringLayout else {
            openFreshLaunchWindow()
            return reopened()
        }
        guard let server = terminalServer, ownsServerTerminals, layoutSync == nil else {
            newWindow(initialCWD: nil, atLaunch: true)
            return reopened()
        }
        let written = lastWindowSync?.pendingWrite
        restoreLayout(
            load: {
                await written?.value
                return try await server.loadDocument(named: LayoutDocument.name)
            },
            terminals: { try await server.relaunchTerminals() },
            removed: { await server.removedTerminals(among: $0) },
            ended: { await server.endedTerminals(among: $0) },
            budget: Self.layoutLoadSeconds, then: reopened)
    }

    private func beginQuit() {
        isQuitting = true
        agentSetupOffer.stop()
        machineAdds.stop()
        onboarding.close(rememberingLaunchIn: windowFrames)
    }

    func applicationWillTerminate(_ notification: Notification) {
        beginQuit()
        keepAwake.endOwnHold()
        navSocket?.stop()
        controlSocket?.stop()
    }

    /// `windowWillClose` does not fire on termination, so quit has to tear each window down itself.
    private func tearDownAllWindows(then completion: @escaping () -> Void) {
        beginQuit()
        keepPages { self.tearDownKeptWindows(then: completion) }
    }

    private func tearDownKeptWindows(then completion: @escaping () -> Void) {
        let written = finishLayout()
        for wc in windows { wc.endToolFloats() }
        terminalServer?.detachAll()
        if let server = terminalServer {
            written.enter()
            Task {
                await server.settleEnds(within: Self.quitEndsBudget)
                written.leave()
            }
        }
        for wc in windows { wc.tearDownForQuit() }
        written.enter()
        Task {
            await PageFolders.shared.settleStops(within: .seconds(Self.quitEndsBudget))
            written.leave()
        }
        drainSessionSweeps { written.notify(queue: .main, execute: completion) }
    }

    private func makeLayoutSync(_ server: TerminalServer, restored: [String?: LayoutSync.Restored]) -> LayoutSync {
        let documents = LayoutSync.Documents(
            read: { [weak server] machine in
                guard let server else { throw CancellationError() }
                return try await server.loadDocument(named: LayoutDocument.name, on: machine)
            },
            write: { [weak server] machine, json, version in
                guard let server else { throw CancellationError() }
                return try await server.saveDocument(
                    named: LayoutDocument.name, json: json, version: version, on: machine)
            })
        return LayoutSync(
            documents: documents, restored: restored, core: { [weak server] in server?.coreID },
            capture: { [weak self, weak server] machine in
                guard let self else { return LayoutDocument(workspaces: []) }
                let address = { (surface: TerminalSurface) in server?.address(of: surface) }
                let workspaces = self.windows.flatMap { $0.layout(address: address) { $0.machineID == machine } }
                guard machine == nil else { return LayoutDocument(workspaces: workspaces) }
                self.layoutViews.remember(self.windows.map { $0.layoutView(address: address) })
                return LayoutDocument(workspaces: workspaces, core: server?.coreID)
            },
            apply: { [weak self] machine, document in await self?.applyLayout(document, on: machine) ?? {} },
            keepCopy: { [weak self] in self?.layoutCopies.keep($0) })
    }

    // A new workspace opens beside its machine's others, else in the key window. The last window closing stops the sync.
    private func applyLayout(_ document: LayoutDocument, on machine: String?) async -> () -> Void {
        guard let server = terminalServer else { return {} }
        let address = { (surface: TerminalSurface) in server.address(of: surface) }
        let showing = { [weak self] in (self?.windows ?? []).flatMap { $0.layout(address: address) } }
        let named = document.withholdingUnnamed(shownIn: LayoutDocument(workspaces: showing()))
        let shownTabs = Dictionary(showing().map { ($0.key, Set($0.tabs.map(\.key))) }) { first, _ in first }
        let shownAddresses = Set(showing().flatMap { $0.tabs.flatMap(\.terminals) }.compactMap(\.terminal))
        let listsTokens = named.workspaces.flatMap { $0.tabs.flatMap(\.terminals) }.contains {
            $0.pane == nil && $0.terminal.map(shownAddresses.contains) == false
        }
        let everywhere = listsTokens ? (try? await server.liveTerminals(onEveryMachine: true)) ?? [] : []
        let document = named.takingTokens(from: everywhere)
        let added = document.workspaces.filter { shownTabs[$0.key] == nil }
        let gaining = document.workspaces.filter { workspace in
            shownTabs[workspace.key].map { shown in !workspace.tabs.allSatisfy { shown.contains($0.key) } } == true
        }
        var restore: LayoutRestore?
        if !(added + gaining).isEmpty {
            let live = machine == nil ? (try? await server.relaunchTerminals().live) ?? [] : []
            restore = await LayoutRestore.resolved(
                document: LayoutDocument(workspaces: machine == nil ? added + gaining : [], core: document.core),
                elsewhere: machine.map { [LayoutRestore.MachineWorkspaces(machineID: $0, workspaces: added + gaining)] }
                    ?? [],
                live: live, liveElsewhere: everywhere, endedForGood: [], removed: [], endedParents: [],
                core: server.coreID, views: [], configRoot: ConfigLoader.defaultRoot)
        }
        return { [weak self] in
            guard let self else { return }
            let open = Set(showing().map(\.key))
            let restored = restore?.windows.flatMap(\.workspaces) ?? []
            let opening = restored.filter { !open.contains($0.layout.key) }
            let gained = Dictionary(restored.map { ($0.layout.key, $0) }) { first, _ in first }
            let holding = { (wc: WindowController) in !wc.layout(address: address) { $0.machineID == machine }.isEmpty }
            let target = self.windows.first(where: holding) ?? self.keyController() ?? self.windows.first
            IncomingLayout(
                workspaces: document.workspaces, machine: machine, opening: opening, gaining: gained, address: address,
                detach: { server.detach($0) }
            ).apply(to: self.windows, openingIn: target)
        }
    }

    // The teardown empties every window, so the last capture has to come before it.
    private func finishLayout() -> DispatchGroup {
        let written = DispatchGroup()
        guard let layoutSync = layoutSync ?? lastWindowSync else { return written }
        written.enter()
        layoutSync.finish(within: Self.quitLayoutBudget) { written.leave() }
        return written
    }

    private func drainSessionSweeps(then completion: @escaping () -> Void) {
        ShellSessionReaper.shared.drainForQuit(
            timeout: ShellSessionReaper.quitSweepBudget, completion: completion)
    }

    @objc func quitZenTerm(_ sender: Any?) {
        let event = NSApp.currentEvent
        let origin = QuitOrigin(of: event)
        quitAsker = origin
        let type = event.map { "\($0.type.rawValue)" } ?? "none"
        let source = event?.cgEvent.map { "\($0.getIntegerValueField(.eventSourceUnixProcessID))" } ?? "none"
        Log.info("quit asked by \(origin): event type \(type), source pid \(source)", category: .app)
        terminate(sender)
        quitAsker = nil
    }

    @objc func quitAndEndPrograms(_ sender: Any?) {
        askToEndPrograms(askedBy: QuitOrigin(of: NSApp.currentEvent))
    }

    private func askToEndPrograms(askedBy origin: QuitOrigin) {
        guard let key = controlTarget() else {
            endProgramsAskOnOpen = origin
            return reopenWindows()
        }
        let restore = onboarding.onQuitCancel(in: key)
        key.window.makeKeyAndOrderFront(nil)
        key.forms.presentConfirm(
            CloseWarning.prompt(keeping: .quitEndingThem), scope: .window,
            onConfirm: { [weak self] in
                self?.endsProgramsAtQuit = true
                self?.quitAsker = origin
                self?.terminate(nil)
                self?.quitAsker = nil
            }, onCancel: restore)
    }

    private func terminate(_ sender: Any?) {
        #if DEBUG
            if let terminateForTesting { return terminateForTesting(sender) }
        #endif
        NSApp.terminate(sender)
    }

    // A served program outlives the teardown's detach, so each one is ended through the server before the reply.
    private func quitEndingPrograms(keptBy server: TerminalServer?) -> NSApplication.TerminateReply {
        tearDownAllWindows {
            Task {
                await server?.endEveryTerminal(by: .user, within: Self.endProgramsBudget)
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
        let origin = quitAsker ?? QuitOrigin(of: NSAppleEventManager.shared().currentAppleEvent)
        quitAsker = nil
        if !quitConfirmPending || origin == .person { quitOrigin = origin }
        if endsProgramsAtQuit { return quitEndingPrograms(keptBy: kept) }
        guard let key = controlTarget() else {
            beginQuit()
            let written = finishLayout()
            keepPages {
                self.worktreeRemovals.whenIdle {
                    self.drainSessionSweeps {
                        written.notify(queue: .main) { self.replyToQuit(mayEndSession: kept == nil) }
                    }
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
                tabCount: tabCount, windowCount: windows.count,
                naming: windows.count == 1 ? key.runningNamesInWindow() : [])
            : CloseWarning.prompt(keeping: .quit)
        let restore = onboarding.onQuitCancel(in: key)
        key.window.makeKeyAndOrderFront(nil)
        key.forms.presentConfirm(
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
                restore?()
            })
        return .terminateLater
    }

    // A session quit did not ask about stays running, even if its worktree went while quit waited.
    private func replyToQuit(mayEndSession: Bool) {
        let endsSession = mayEndSession ? terminalServer : nil
        let quitter = quitOrigin == .person ? launchingPane : nil
        guard endsSession != nil || quitter != nil else { return NSApp.reply(toApplicationShouldTerminate: true) }
        Task {
            if let quitter {
                await TerminalServer.tellUserQuit(quitter.terminal, socket: quitter.socket, within: Self.userQuitBudget)
            }
            if let endsSession {
                await WorktreeServerSessions.endIfWorktreeGone(
                    endsSession, build: ServerIdentity.build, bundleURL: Bundle.main.bundleURL,
                    session: ServerIdentity.session(flavor: SocketFlavor.current),
                    environment: WorktreeServerSessions.environment)
            }
            NSApp.reply(toApplicationShouldTerminate: true)
        }
    }

    private static let userQuitBudget: TimeInterval = 0.3

    #if DEBUG
        var terminateForTesting: ((Any?) -> Void)?
        var quitAskerForTesting: QuitOrigin? { quitAsker }

        func addWindowForTesting(atLaunch: Bool = false) { newWindow(initialCWD: nil, atLaunch: atLaunch) }

        func restoreLayoutForTesting(
            load: @escaping () async throws -> Data?, live: @escaping () async throws -> [LiveTerminal] = { [] },
            budget: TimeInterval, retryDelays: [TimeInterval] = [], then restored: @escaping () -> Void = {}
        ) {
            restoreLayout(
                load: { try await load().map { StoredDocument(json: $0, version: 0) } },
                terminals: { RelaunchTerminals(live: try await live()) }, removed: { _ in [] },
                ended: { _ in [] }, budget: budget, retryDelays: retryDelays, then: restored)
        }

        var isRecordingLayoutForTesting: Bool { layoutSync != nil }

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

        func quitTeardownForTesting(then completion: @escaping () -> Void) {
            tearDownAllWindows(then: completion)
        }
    #endif
}
