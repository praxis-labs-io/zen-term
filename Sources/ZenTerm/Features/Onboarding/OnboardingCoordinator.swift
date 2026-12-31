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
    private let pickers: PickersScreen
    private let agents: AgentsScreen
    private let steps: [OnboardingNavigation.Screen: any OnboardingStep]
    private let stage = StepStage()

    init(
        window: ShowcaseWindow, navigation: OnboardingNavigation = OnboardingNavigation(),
        agentSetup: AgentOptIn.Setup, workspaces: @escaping () -> OpenWorkspaces = { .home }
    ) {
        self.navigation = navigation
        self.window = window
        agents = AgentsScreen(setup: agentSetup)
        pickers = PickersScreen(open: workspaces)
        steps = [.pickers: pickers, .agents: agents, .ready: ReadyScreen()]
        agents.onChange = { [weak self] in self?.agentsDidChange() }
    }

    func start(onDismiss: @escaping () -> Void = {}) {
        window.onDismiss = { [self] in
            navigation.send(.dismiss)
            onDismiss()
        }
        present()
    }

    func workspacesDidChange() { pickers.refresh() }

    // AppKit leaves the keyboard on the window or on a row that can no longer be turned on.
    private func agentsDidChange() {
        footer.update(.agents, agents.optIn.advance)
        let focused = window.firstResponder
        guard footer.primary.isEnabled, focused === window || focused?.acceptsFirstResponder == false else { return }
        window.makeFirstResponder(footer.primary)
    }

    private func send(_ action: OnboardingNavigation.Action) {
        guard navigation.screen == .agents else { return navigate(action) }
        agents.optIn.handle(action) { [weak self] in self?.navigate($0) }
    }

    private func navigate(_ action: OnboardingNavigation.Action) {
        let leavingWelcome = navigation.screen == .welcome
        guard navigation.send(action) else { return }
        if navigation.exit != nil { window.dismiss() } else { present(fromWelcome: leavingWelcome) }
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
        let departing = fromWelcome ? welcome.leave() : nil
        window.present { visit in
            let direction = navigation.direction
            let piece = step.mount(OnboardingStepContext(lifetime: visit, direction: direction))
            let pair = StepPair(step.idea, piece: piece.view)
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
