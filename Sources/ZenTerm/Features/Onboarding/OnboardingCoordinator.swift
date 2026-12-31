import AppKit
import TerminalKit

final class OnboardingCoordinator {
    private let window: ShowcaseWindow
    private let navigation: OnboardingNavigation
    // The footer has focus before the landing shows it, so a second Return would skip a step nobody has seen.
    private lazy var footer: OnboardingFooter = OnboardingFooter { [weak self] in
        guard let self, footer.alphaValue > 0 else { return }
        send($0)
    }
    private let welcome = WelcomeScreen()
    private let workspaceSetup: OnboardingWorkspaceSetup
    private let workspaces: WorkspacesScreen
    private let machines: MachinesScreen
    private let pickers: PickersScreen
    private let agents: AgentsScreen
    private let ready: ReadyScreen
    private let steps: [OnboardingNavigation.Screen: any OnboardingStep]
    private let stage = StepStage()

    init(
        window: ShowcaseWindow, navigation: OnboardingNavigation = OnboardingNavigation(),
        agentSetup: AgentOptIn.Setup, machines adds: MachineAdds,
        workspaceAccess: OnboardingWorkspaceSetup.Access = .init(),
        probeAgents: @escaping OnboardingReadyAgents.Probe
    ) {
        self.navigation = navigation
        self.window = window
        agents = AgentsScreen(setup: agentSetup)
        let setup = OnboardingWorkspaceSetup(folders: navigation.folders, access: workspaceAccess) {
            navigation.saveFolders($0)
        }
        workspaceSetup = setup
        workspaces = WorkspacesScreen(setup: setup)
        machines = MachinesScreen(adds: adds)
        pickers = PickersScreen(open: { setup.list.picker() })
        ready = ReadyScreen(setup: setup, read: agentSetup.read, probe: probeAgents)
        steps = [.workspaces: workspaces, .machines: machines, .pickers: pickers, .agents: agents, .ready: ready]
        ready.onStart = { [weak self] request, refused in self?.start(request, refused: refused) }
        ready.onConnect = { [weak self] in self?.send(.back) }
        agents.onChange = { [weak self] in self?.agentsDidChange() }
        setup.onChange = { [weak self] in
            self?.workspaces.refresh()
            self?.pickers.refresh()
            self?.ready.render()
        }
        machines.onChange = { [weak self] in self?.keepKeyboardInUse() }
        machines.onEnterAddress = { [weak self] in self?.enterMachineAddress($0) }
    }

    func start(onDismiss: @escaping () -> Void = {}) {
        window.onDismiss = { [self] in
            workspaceSetup.cancel()
            navigation.send(.dismiss)
            machines.adds.onboardingClosed()
            onDismiss()
        }
        window.onUncovered = { [weak self] in
            DispatchQueue.main.async { self?.machines.adds.windowIsFree() }
        }
        present()
        machines.adds.onboardingOpened(in: .showcase(window))
    }

    func workspacesDidChange() { workspaceSetup.changed() }

    func refreshWorkspaceEntries() {
        switch navigation.screen {
        case .workspaces, .pickers: workspaceSetup.refresh()
        case .ready:
            workspaceSetup.refresh()
            ready.refreshAgents()
        default: break
        }
    }

    private func agentsDidChange() {
        guard !workspaceSetup.isFinishing else { return }
        footer.update(.agents, agents.optIn.advance)
        keepKeyboardInUse()
    }

    // AppKit leaves the keyboard on the window or on a row that no longer does anything.
    private func keepKeyboardInUse() {
        let focused = window.firstResponder
        guard window.card == nil, footer.primary.isEnabled,
            focused === window || focused?.acceptsFirstResponder == false
        else { return }
        window.makeFirstResponder(footer.primary)
    }

    // The card only takes the address. The add it starts is held with the others, so it outlives this window too.
    private func enterMachineAddress(_ draft: MachineAdd?) {
        weak var shown: MachineSetupOverlay?
        let adds = machines.adds
        let close = { [weak window] in
            window?.closeCard(shown)
            return
        }
        let card = MachineSetupOverlay(
            purpose: .add(taken: adds.taken, suggestions: { [] }), draft: draft,
            makeSetup: { job in
                guard case .add(let target, let name) = job else { return nil }
                close()
                adds.add(target, name: name, replacing: draft.map { MachineAdd.storedTarget($0.target) })
                return nil
            },
            onAdded: { _ in close() }, onCancel: close)
        shown = card
        _ = window.presentCard(card)
    }

    private func send(_ action: OnboardingNavigation.Action) {
        guard !workspaceSetup.isFinishing else { return }
        guard navigation.screen == .agents else { return navigate(action) }
        agents.optIn.handle(action) { [weak self] in self?.navigate($0) }
    }

    private func navigate(_ action: OnboardingNavigation.Action) {
        let screen = navigation.screen
        if action == .skip && screen.canSkip || action == .advance && screen.next == nil {
            ready.cancelStart()
            workspaceSetup.finish { [weak self] in self?.complete(action) }
            showWorkspaceWait()
        } else if navigation.send(action) {
            present(fromWelcome: screen == .welcome)
        }
    }

    private func showWorkspaceWait() {
        guard workspaceSetup.isFinishing else { return }
        footer.waitForWorkspaces { [weak self] in self?.cancelWorkspaceWait() }
        window.makeFirstResponder(footer.back)
    }

    private func cancelWorkspaceWait() {
        ready.cancelStart()
        workspaceSetup.cancel()
        workspaceSetup.changed()
        let screen = navigation.screen
        footer.update(screen, screen == .agents ? agents.optIn.advance : .proceed)
        window.makeFirstResponder(footer.primary)
    }

    private func start(_ request: OnboardingWorkspaceSetup.Launch, refused: @escaping () -> Void) {
        workspaceSetup.start(
            request, then: { [weak self] in self?.complete(.advance) },
            refused: { [weak self] in
                self?.footer.update(.ready)
                refused()
            })
        showWorkspaceWait()
    }

    private func complete(_ action: OnboardingNavigation.Action) {
        if navigation.send(action) { window.dismiss() }
    }

    private func take(_ event: NSEvent) -> Bool {
        guard let action = navigation.action(for: event) else { return false }
        if !event.isARepeat, footer.alphaValue > 0 { send(action) }
        return true
    }

    private func present(fromWelcome: Bool = false) {
        guard let step = steps[navigation.screen] else {
            return window.present { visit in
                welcome.mount(visit) { [weak self] in
                    guard let self, navigation.screen == .welcome else { return }
                    send(.advance)
                }
            }
        }
        refreshWorkspaceEntries()
        let departing = fromWelcome ? welcome.leave() : nil
        window.present { visit in
            let direction = navigation.direction
            if step === agents { ready.prepareAgents() }
            let piece = step.mount(OnboardingStepContext(lifetime: visit, direction: direction))
            let pair = StepPair(step.idea, piece: piece.view)
            if step === ready { ready.onText = { [weak pair] in pair?.setText($0) } }
            stage.show(pair, stage.pair == nil ? nil : direction == .forward ? .on : .back)
            footer.update(navigation.screen, navigation.screen == .agents ? agents.optIn.advance : .proceed)
            var composition = ShowcaseWindow.Composition(content: stage)
            composition.controls = footer
            composition.focusStops = { [footer] in piece.focusStops() + footer.focusStops }
            let landed = navigation.prefersBackFocus ? footer.back : footer.primary
            composition.initialFocus = piece.initialFocus ?? landed
            composition.onKey = { [weak self] in self?.take($0) ?? false }
            if let departing {
                typealias Beat = Motion.Brand.Leave
                composition.departing = departing
                composition.landing = BrandLanding(
                    panels: pair.cards,
                    parts: pair.cards.map { .init(view: $0, beat: Beat.panels, span: Beat.panelsSpan) }
                        + [.init(view: footer, beat: Beat.footer, span: Beat.footerSpan)])
                departing.land(on: composition.landing, lifetime: visit)
            }
            return composition
        }
    }
}
