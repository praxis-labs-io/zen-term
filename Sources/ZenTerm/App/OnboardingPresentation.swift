import AppKit

final class OnboardingPresentation: NSObject, NSMenuItemValidation {
    enum Request { case recover, replay, unavailable }
    enum Source {
        case help
        case dock(hasVisibleWindows: Bool, minimized: Bool)
    }

    final class Recovery<Window: AnyObject> {
        var window: Window?

        func request(hasSession: Bool, blocked: Bool, via source: Source = .help) -> Request {
            guard !blocked else { return .unavailable }
            if case .dock(let visible, let minimized) = source {
                guard window != nil, !hasSession || (minimized && !visible) else { return .unavailable }
                return .recover
            }
            if window != nil { return .recover }
            return hasSession ? .replay : .unavailable
        }

        func dismiss(_ closing: Window) -> Bool {
            guard window === closing else { return false }
            window = nil
            return true
        }

        func afterCancel(
            wasKey: Bool, stillAtPrompt: @escaping () -> Bool, restore: @escaping (Window) -> Void
        ) -> (() -> Void)? {
            guard wasKey, let window else { return nil }
            return { [weak self, weak window] in
                guard let window, self?.window === window, stillAtPrompt() else { return }
                restore(window)
            }
        }
    }

    private let offers: AgentSetupOffer
    private let machines: MachineAdds
    private let defaults: UserDefaults
    private let session: () -> WindowController?
    private let workspaceSession: (Bool) -> OnboardingWorkspaceSession?
    private let loadRemoteWorkspaces: (@escaping ([OnboardingWorkspaceSetup.Row]) -> Void) -> Void
    private let onDismiss: () -> Void
    private let recovery = Recovery<ShowcaseWindow>()
    private weak var coordinator: OnboardingCoordinator?
    private var window: ShowcaseWindow? { recovery.window }
    var isOpen: Bool { window != nil }

    init(
        offers: AgentSetupOffer, machines: MachineAdds, defaults: UserDefaults,
        session: @escaping () -> WindowController?,
        workspaceSession: @escaping (Bool) -> OnboardingWorkspaceSession?,
        loadRemoteWorkspaces: @escaping (@escaping ([OnboardingWorkspaceSetup.Row]) -> Void) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.workspaceSession = workspaceSession
        self.loadRemoteWorkspaces = loadRemoteWorkspaces
        self.onDismiss = onDismiss
        self.session = session
        self.defaults = defaults
        self.offers = offers
        self.machines = machines
    }

    func launch(frame: NSRect?, handoff: @escaping (NSRect, NSWindow?) -> Void) {
        guard !isOpen, let navigation = OnboardingNavigation.begin(.launch, in: defaults) else { return }
        present(navigation, returningTo: nil, frame: frame)
        window?.onWillDismiss = { tour in
            guard !tour.isMiniaturized else { return }
            handoff(tour.frame, tour.fallbackWindow)
        }
    }

    private func request(from source: WindowController?, via origin: Source = .help) -> Request {
        let key = NSApp.keyWindow
        let blocked =
            source.map {
                $0.search.isActive || $0.scrollMode.isActive || $0.isConfirmOpen || $0.isModalOverlayOpen
                    || $0.window.attachedSheet != nil
            } ?? false
        return recovery.request(
            hasSession: source != nil,
            blocked: blocked || (key is ShowcaseWindow && key !== window) || window?.isDismissing == true,
            via: origin)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { request(from: session()) != .unavailable }

    @objc func replay(_ sender: Any?) {
        let source = session()
        switch request(from: source) {
        case .recover: recover()
        case .replay:
            guard let navigation = OnboardingNavigation.begin(.replay, in: defaults) else { return }
            present(navigation, returningTo: source?.window, frame: nil)
        case .unavailable: break
        }
    }

    // Order before restoration, not after loading the artwork. Neither operation should take key back.
    private func present(_ navigation: OnboardingNavigation, returningTo source: NSWindow?, frame: NSRect?) {
        let showcase = ShowcaseWindow(title: "Welcome to ZenTerm", returningTo: source, openingFrame: frame)
        recovery.window = showcase
        offers.pause()
        let dismissed = { [weak self, weak showcase] in
            guard let self, let showcase, recovery.dismiss(showcase) else { return }
            onDismiss()
        }
        showcase.onDismiss = dismissed
        showcase.makeKeyAndOrderFront(nil)
        Task { [weak self, weak showcase] in
            await ShowcaseResources.prepare()
            guard let self, let showcase, window === showcase else { return }
            let coordinator = OnboardingCoordinator(
                window: showcase, navigation: navigation, agentSetup: .live(offers: offers), machines: machines,
                workspaceAccess: workspaceAccess(for: navigation, in: showcase),
                probeAgents: OnboardingReadyAgents.probe)
            self.coordinator = coordinator
            coordinator.start(onDismiss: dismissed)
        }
    }

    func orderLaunchWindow(_ session: NSWindow) {
        guard let window else { return session.makeKeyAndOrderFront(nil) }
        window.fallbackWindow = session
        if window.isVisible {
            session.order(.below, relativeTo: window.windowNumber)
        } else {
            session.orderBack(nil)
        }
    }

    func workspacesDidChange() { coordinator?.workspacesDidChange() }

    func refreshWorkspaceEntries() { coordinator?.refreshWorkspaceEntries() }

    private func workspaceAccess(
        for navigation: OnboardingNavigation, in showcase: ShowcaseWindow
    ) -> OnboardingWorkspaceSetup.Access {
        let launch = navigation.resumesLaunch
        return OnboardingWorkspaceSetup.Access(
            session: { [workspaceSession] in
                workspaceSession(launch)?.snapshot ?? .init(isReady: false, hasWindow: false)
            },
            load: { ConfigLoader.loadWorkspaces(completion: $0) },
            loadRemote: loadRemoteWorkspaces,
            commit: { [workspaceSession, weak showcase] folders, existing, entries in
                guard let showcase else { return false }
                return workspaceSession(launch)?.open(
                    folders, existing: existing, configured: entries, returningTo: showcase) ?? false
            },
            start: { [workspaceSession, weak showcase] request, folders, existing, entries in
                guard let showcase else { return false }
                return workspaceSession(launch)?.open(
                    folders, existing: existing, configured: entries, returningTo: showcase, starting: request) ?? false
            })
    }

    private func recover() {
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
        refreshWorkspaceEntries()
    }

    func reopen(hasVisibleWindows: Bool) -> Bool {
        guard let window else { return false }
        let dock = Source.dock(hasVisibleWindows: hasVisibleWindows, minimized: window.isMiniaturized)
        guard request(from: session(), via: dock) == .recover else { return false }
        recover()
        return true
    }

    // Replacing a confirmation cancels the old one before installing the new one.
    func onQuitCancel(in host: WindowController) -> (() -> Void)? {
        guard
            let resume = recovery.afterCancel(
                wasKey: window?.isKeyWindow == true,
                stillAtPrompt: { [weak host] in
                    guard let host, NSApp.isActive, host.window.isKeyWindow, host.window.isVisible else { return false }
                    return !host.isConfirmOpen && !host.isModalOverlayOpen
                },
                restore: { window in
                    if window.isVisible && !window.isDismissing { window.makeKeyAndOrderFront(nil) }
                })
        else { return nil }
        return { DispatchQueue.main.async { resume() } }
    }

    func close(rememberingLaunchIn frames: WindowFrameMemory) {
        guard let window else { return }
        // Only launch has a pending frame handoff. Quitting bypasses it.
        if window.onWillDismiss != nil { frames.remember(window, placedFrame: window.frame) }
        window.closeWithoutRestoringFocus()
    }
}
