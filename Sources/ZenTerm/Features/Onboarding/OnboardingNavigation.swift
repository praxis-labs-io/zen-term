import Foundation

final class OnboardingNavigation {
    enum Screen: Int, CaseIterable {
        case welcome, workspaces, tools, pickers, agents, pages, connect

        var canGoBack: Bool { self != .welcome && self != .workspaces }
        var canSkip: Bool { self != .welcome && self != .connect }
    }

    enum Action { case advance, back, skip, dismiss }
    enum Direction { case forward, backward }
    enum Exit { case skipped, finished, dismissed }

    enum Visit { case launch, replay }

    // Another copy of the app may finish while this one is open. Completion wins over progress.
    static func begin(_ visit: Visit, in defaults: UserDefaults, version: Int = 1) -> OnboardingNavigation? {
        guard visit == .launch else { return OnboardingNavigation() }
        let key = "Onboarding.v\(version)"
        let complete = -1
        let saved = defaults.integer(forKey: key)
        guard saved != complete else { return nil }
        let navigation = OnboardingNavigation()
        navigation.screen = Screen(rawValue: saved) ?? .welcome
        navigation.record = { screen, exit in
            guard defaults.integer(forKey: key) != complete else { return }
            switch exit {
            case .skipped, .finished: defaults.set(complete, forKey: key)
            case .dismissed: break
            case nil: defaults.set(screen.rawValue, forKey: key)
            }
        }
        navigation.record?(navigation.screen, nil)
        return navigation
    }

    private var record: ((Screen, Exit?) -> Void)?
    private(set) var screen = Screen.welcome
    private(set) var direction = Direction.forward
    private(set) var exit: Exit?

    var prefersBackFocus: Bool { direction == .backward && screen.canGoBack }

    @discardableResult
    func send(_ action: Action) -> Bool {
        guard exit == nil else { return false }
        switch action {
        case .advance:
            if let next = Screen(rawValue: screen.rawValue + 1) {
                direction = .forward
                screen = next
            } else {
                exit = .finished
            }
        case .back:
            guard screen.canGoBack, let previous = Screen(rawValue: screen.rawValue - 1) else { return false }
            direction = .backward
            screen = previous
        case .skip:
            guard screen.canSkip else { return false }
            exit = .skipped
        case .dismiss:
            exit = .dismissed
        }
        record?(screen, exit)
        return true
    }
}
