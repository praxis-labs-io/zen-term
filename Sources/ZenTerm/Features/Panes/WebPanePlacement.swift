import PaneKit

nonisolated enum WebPanePlacement: CaseIterable, Hashable, Sendable {
    case newTab, left, right, up, down

    var side: Direction? {
        switch self {
        case .newTab: return nil
        case .left: return .left
        case .right: return .right
        case .up: return .up
        case .down: return .down
        }
    }

    var actionToken: String {
        switch self {
        case .newTab: return "new_web_pane_tab"
        case .left: return "new_web_pane_left"
        case .right: return "new_web_pane_right"
        case .up: return "new_web_pane_up"
        case .down: return "new_web_pane_down"
        }
    }

    var commandTitle: String {
        switch self {
        case .newTab: return "New Web Pane in New Tab"
        case .left: return "New Web Pane Left"
        case .right: return "New Web Pane Right"
        case .up: return "New Web Pane Up"
        case .down: return "New Web Pane Down"
        }
    }

    func openTitle(_ address: String) -> String {
        switch self {
        case .newTab: return "Open \(address) in New Tab"
        case .left: return "Open \(address) in New Pane Left"
        case .right: return "Open \(address) in New Pane Right"
        case .up: return "Open \(address) in New Pane Up"
        case .down: return "Open \(address) in New Pane Down"
        }
    }
}
