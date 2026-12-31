import PaneKit

import enum ZenTermCore.CommandId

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

    var command: CommandId {
        switch self {
        case .newTab: return .newPageTab
        case .left: return .newPageLeft
        case .right: return .newPageRight
        case .up: return .newPageUp
        case .down: return .newPageDown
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
