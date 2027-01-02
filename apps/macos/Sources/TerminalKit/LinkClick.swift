import Foundation

// A ⌘-click on a link the program under it never sees. Its release opens the link only while the press still stands.
struct LinkClick {
    enum Release: Equatable {
        case notOurs
        case cancelled
        case opens(String)
    }

    private enum State {
        case idle
        case pressed(String, at: CGPoint)
        case cancelled
    }

    private var state = State.idle

    var isPressed: Bool {
        if case .pressed = state { return true }
        return false
    }

    // A second click of a double click opens nothing, so one double click opens one page.
    mutating func press(_ link: String, at point: CGPoint, clickCount: Int) {
        state = clickCount > 1 ? .cancelled : .pressed(link, at: point)
    }

    mutating func drag(to point: CGPoint, cell: CGSize) {
        guard case .pressed(_, let start) = state else { return }
        if abs(point.x - start.x) >= cell.width || abs(point.y - start.y) >= cell.height { state = .cancelled }
    }

    mutating func cancel() {
        if isPressed { state = .cancelled }
    }

    mutating func reset() { state = .idle }

    mutating func release(over link: () -> String?) -> Release {
        defer { state = .idle }
        switch state {
        case .idle: return .notOurs
        case .cancelled: return .cancelled
        case .pressed(let pressed, _): return link() == pressed ? .opens(pressed) : .cancelled
        }
    }
}
