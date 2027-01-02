import ControlProtocol
import Foundation
import PaneKit

// Where an app puts a terminal it adopts, from its `zen.place` label: `float`, `tab`, `workspace`, `right:<address>`,
// `down:<address>`.
nonisolated enum PanePlacement: Equatable, Sendable {
    case float
    case tab
    case workspace
    // The address is the label's, as the terminal's own server names it.
    case beside(String, PaneDirection)

    init?(label: String) {
        switch label {
        case "float": self = .float
        case "tab": self = .tab
        case "workspace": self = .workspace
        default:
            guard let colon = label.firstIndex(of: ":"),
                let direction = PaneDirection(rawValue: String(label[..<colon]))
            else { return nil }
            let address = String(label[label.index(after: colon)...])
            guard !address.isEmpty else { return nil }
            self = .beside(address, direction)
        }
    }
}

extension PaneDirection {
    // A pane to the right splits the width, a pane below splits the height.
    var axis: SplitAxis {
        switch self {
        case .right: .vertical
        case .down: .horizontal
        }
    }
}
