import AppKit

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
    private let pickers: PickersScreen
    private let agents: AgentsScreen
    private let ready: ReadyScreen
    private let steps: [OnboardingNavigation.Screen: any OnboardingStep]
    private let stage = StepStage()

    init(
        window: ShowcaseWindow, navigation: OnboardingNavigation = OnboardingNavigation(),
        agentSetup: AgentOptIn.Setup, workspaceAccess: OnboardingWorkspaceSetup.Access = .init(),
        probeAgents: @escaping OnboardingReadyAgents.Probe = { $0(.found([])) }
    ) {
        self.navigation = navigation
        self.window = window
        agents = AgentsScreen(setup: agentSetup)
        let setup = OnboardingWorkspaceSetup(folders: navigation.folders, access: workspaceAccess) {
            navigation.saveFolders($0)
        }
        workspaceSetup = setup
        workspaces = WorkspacesScreen(setup: setup)
        pickers = PickersScreen(open: { setup.list.picker() })
        ready = ReadyScreen(setup: setup, read: agentSetup.read, probe: probeAgents)
        steps = [.workspaces: workspaces, .pickers: pickers, .agents: agents, .ready: ready]
        ready.onStart = { [weak self] request, refused in self?.start(request, refused: refused) }
        agents.onChange = { [weak self] in self?.agentsDidChange() }
        setup.onChange = { [weak self] in
            self?.workspaces.refresh()
            self?.pickers.refresh()
            self?.ready.render()
        }
    }

    func start(onDismiss: @escaping () -> Void = {}) {
        window.onDismiss = { [self] in
            workspaceSetup.cancel()
            navigation.send(.dismiss)
            onDismiss()
        }
        present()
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

    // AppKit leaves the keyboard on the window or on a row that can no longer be turned on.
    private func agentsDidChange() {
        guard !workspaceSetup.isFinishing else { return }
        footer.update(.agents, agents.optIn.advance)
        let focused = window.firstResponder
        guard footer.primary.isEnabled, focused === window || focused?.acceptsFirstResponder == false else { return }
        window.makeFirstResponder(footer.primary)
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

    private func start(_ request: OnboardingAgentStart, refused: @escaping () -> Void) {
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
