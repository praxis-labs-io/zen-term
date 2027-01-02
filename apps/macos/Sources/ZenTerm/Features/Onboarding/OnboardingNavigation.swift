import AppKit

final class OnboardingNavigation {
    // Saved by name, so a step added between two others leaves everyone's place alone.
    enum Screen: String, CaseIterable {
        case welcome, workspaces, machines, pickers, agents, ready

        var place: Int { Self.allCases.firstIndex(of: self) ?? 0 }
        var next: Screen? { place + 1 < Self.allCases.count ? Self.allCases[place + 1] : nil }
        var previous: Screen? { place > 1 ? Self.allCases[place - 1] : nil }
        var canGoBack: Bool { previous != nil }
        var canSkip: Bool { self != .welcome && next != nil }
    }

    enum Action { case advance, back, skip, dismiss }
    enum Direction { case forward, backward }
    enum Exit { case skipped, finished, dismissed }

    enum Visit { case launch, replay }

    static func begin(_ visit: Visit, in defaults: UserDefaults) -> OnboardingNavigation? {
        guard visit == .launch else { return OnboardingNavigation() }
        let progress = OnboardingProgressStore(defaults)
        guard !progress.isComplete else { return nil }
        let navigation = OnboardingNavigation()
        navigation.screen = progress.screen
        navigation.progress = progress
        navigation.record = { screen, exit in
            switch exit {
            case .skipped, .finished: progress.complete()
            case .dismissed: break
            case nil: progress.screen = screen
            }
        }
        navigation.record?(navigation.screen, nil)
        return navigation
    }

    private var progress: OnboardingProgressStore?
    var resumesLaunch: Bool { progress != nil }
    var folders: [URL] { progress?.folders ?? [] }

    func saveFolders(_ folders: [URL]) { progress?.folders = folders }

    private var record: ((Screen, Exit?) -> Void)?
    private(set) var screen = Screen.welcome
    private(set) var direction = Direction.forward
    private(set) var exit: Exit?

    // Return and the arrows move between steps from anywhere that has no use for them itself. Right stops at the last
    // step, since moving on from there closes the window.
    func action(for event: NSEvent) -> Action? {
        guard KeyboardFocus.isUnmodified(event) else { return nil }
        switch KeyboardFocus.key(for: event) {
        case .activate where KeyboardFocus.isReturn(event): return .advance
        case .right where screen.next != nil: return .advance
        case .left where screen.canGoBack: return .back
        default: return nil
        }
    }

    var prefersBackFocus: Bool { direction == .backward && screen.canGoBack }

    @discardableResult
    func send(_ action: Action) -> Bool {
        guard exit == nil else { return false }
        switch action {
        case .advance:
            if let next = screen.next {
                direction = .forward
                screen = next
            } else {
                exit = .finished
            }
        case .back:
            guard let previous = screen.previous else { return false }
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
