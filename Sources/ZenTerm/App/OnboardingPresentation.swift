import AppKit

final class OnboardingPresentation: NSObject, NSMenuItemValidation {
    private let offers: AgentSetupOffer
    private let defaults: UserDefaults
    private let onDismiss: () -> Void
    private var window: ShowcaseWindow?
    var isOpen: Bool { window != nil }

    init(offers: AgentSetupOffer, defaults: UserDefaults, onDismiss: @escaping () -> Void) {
        self.onDismiss = onDismiss
        self.defaults = defaults
        self.offers = offers
    }

    func launch() {
        guard window == nil, let navigation = OnboardingNavigation.begin(.launch, in: defaults) else { return }
        present(navigation, returningTo: nil)
    }

    private var canReplay: Bool {
        guard window == nil, !(NSApp.keyWindow is ShowcaseWindow) else { return false }
        guard let source = NSApp.keyWindow?.delegate as? WindowController else { return true }
        return !source.search.isActive && !source.scrollMode.isActive
            && !source.isConfirmOpen && !source.isModalOverlayOpen
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { canReplay }

    @objc func replay(_ sender: Any?) {
        guard canReplay, let navigation = OnboardingNavigation.begin(.replay, in: defaults) else { return }
        present(navigation, returningTo: NSApp.keyWindow)
    }

    private func present(_ navigation: OnboardingNavigation, returningTo source: NSWindow?) {
        let showcase = ShowcaseWindow(title: "Welcome to ZenTerm", returningTo: source)
        window = showcase
        offers.isPaused = true
        let dismissed = { [weak self] in
            self?.window = nil
            self?.offers.isPaused = false
            self?.onDismiss()
        }
        showcase.onDismiss = dismissed
        // Order before restoration, not after loading the artwork. Neither operation should take key back.
        showcase.makeKeyAndOrderFront(nil)
        Task { [weak self, weak showcase] in
            await ShowcaseResources.prepare()
            guard let self, let showcase, window === showcase else { return }
            let coordinator = OnboardingCoordinator(
                window: showcase, navigation: navigation, agentSetup: .live(offers: offers))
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

    func reopen() -> Bool {
        guard let window else { return false }
        window.makeKeyAndOrderFront(nil)
        return true
    }

    func close() { window?.close() }
}
