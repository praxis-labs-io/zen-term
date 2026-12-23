import AppKit

final class OnboardingCoordinator {
    private let window: ShowcaseWindow
    private let navigation = OnboardingNavigation()
    private lazy var footer = OnboardingFooter { [weak self] in self?.send($0) }
    private let screens: [OnboardingNavigation.Screen: any OnboardingScreen] = [
        .welcome: WelcomeScreen(),
        .workspaces: WorkspacesScreen(),
        .tools: ToolsScreen(),
        .pickers: PickersScreen(),
        .agents: AgentsScreen(),
        .pages: PagesScreen(),
        .connect: ConnectScreen(),
    ]

    init(window: ShowcaseWindow) {
        self.window = window
    }

    func start() {
        window.onDismiss = { [self] in navigation.send(.dismiss) }
        present()
    }

    private func send(_ action: OnboardingNavigation.Action) {
        guard navigation.send(action) else { return }
        if navigation.exit != nil {
            window.dismiss()
        } else {
            present()
        }
    }

    private func present() {
        let screen = navigation.screen
        guard let slot = screens[screen] else { preconditionFailure("Missing onboarding screen") }
        window.present { visit in
            let context = OnboardingScreenContext(lifetime: visit, direction: navigation.direction) {
                [weak self, weak visit] in
                guard screen == .welcome, visit?.isCancelled == false else { return }
                self?.send(.advance)
            }
            var composition = slot.mount(context)
            if screen != .welcome {
                footer.update(screen)
                composition.controls = footer
                composition.focusStops += footer.focusStops
                if composition.initialFocus == nil {
                    composition.initialFocus = navigation.prefersBackFocus ? footer.back : footer.primary
                }
            }
            return composition
        }
    }
}
