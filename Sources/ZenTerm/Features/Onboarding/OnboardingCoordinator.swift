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
    private let connect: ConnectScreen
    private lazy var screens: [OnboardingNavigation.Screen: any OnboardingScreen] = [
        .welcome: welcome,
        .workspaces: WorkspacesScreen(),
        .tools: ToolsScreen(),
        .pickers: PickersScreen(),
        .agents: AgentsScreen(),
        .pages: PagesScreen(),
        .connect: connect,
    ]

    init(
        window: ShowcaseWindow, navigation: OnboardingNavigation = OnboardingNavigation(), agentSetup: AgentOptIn.Setup
    ) {
        self.navigation = navigation
        self.window = window
        connect = ConnectScreen(setup: agentSetup)
        connect.onFinalAction = { [weak self] in self?.footer.update(.connect, final: $0) }
    }

    func start(onDismiss: @escaping () -> Void = {}) {
        window.onDismiss = { [self] in
            navigation.send(.dismiss)
            onDismiss()
        }
        present()
    }

    private func send(_ action: OnboardingNavigation.Action) {
        guard navigation.screen == .connect else { return navigate(action) }
        connect.optIn.handle(action) { [weak self] in self?.navigate($0, resolving: action == .advance) }
    }

    private func navigate(_ action: OnboardingNavigation.Action, resolving: Bool = false) {
        let leavingWelcome = navigation.screen == .welcome
        guard navigation.send(action) else { return }
        if navigation.exit == .finished, resolving {
            resolve()
        } else if navigation.exit != nil {
            window.dismiss()
        } else {
            present(fromWelcome: leavingWelcome)
        }
    }

    private func resolve() {
        window.present { visit in
            let stage = ShowcaseBrandStage(
                title: "You're ready.", subtitle: "One workspace for you and your agents.",
                entrance: .finish, lifetime: visit)
            let delay = Motion.isReduceMotionEnabled() ? Motion.Brand.hold : Motion.Brand.resolution
            let finish = visit.clock.schedule(after: delay) { [weak window] in
                window?.dismiss(keepingPlayback: true)
            }
            visit.onCancel(finish)
            return ShowcaseWindow.Composition(content: stage)
        }
    }

    private func present(fromWelcome: Bool = false) {
        let screen = navigation.screen
        guard let slot = screens[screen] else { preconditionFailure("Missing onboarding screen") }
        let departing = fromWelcome ? welcome.leave() : nil
        window.present { visit in
            let context = OnboardingScreenContext(
                lifetime: visit, direction: navigation.direction, isLanding: departing != nil
            ) {
                [weak self, weak visit] in
                guard screen == .welcome, visit?.isCancelled == false else { return }
                self?.send(.advance)
            }
            var composition = slot.mount(context)
            if screen != .welcome {
                footer.update(screen, final: screen == .connect ? connect.optIn.finalAction : nil)
                composition.controls = footer
                composition.focusStops += footer.focusStops
                if composition.initialFocus == nil {
                    composition.initialFocus = navigation.prefersBackFocus ? footer.back : footer.primary
                }
            }
            if let departing {
                composition.landing.parts.append((footer, Motion.Brand.Leave.heading))
                departing.land(on: composition.landing, lifetime: visit)
                composition.departing = departing
            }
            return composition
        }
    }
}
