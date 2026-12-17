import PaneKit

nonisolated enum PagePlacement: CaseIterable, Hashable, Sendable {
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
        case .newTab: return "new_page_tab"
        case .left: return "new_page_left"
        case .right: return "new_page_right"
        case .up: return "new_page_up"
        case .down: return "new_page_down"
        }
    }

    var commandTitle: String {
        switch self {
        case .newTab: return "New Page in New Tab"
        case .left: return "New Page Left"
        case .right: return "New Page Right"
        case .up: return "New Page Up"
        case .down: return "New Page Down"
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
