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
        return true
    }
}
